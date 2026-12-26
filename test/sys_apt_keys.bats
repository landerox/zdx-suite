#!/usr/bin/env bats
# shellcheck disable=SC2016,SC2030,SC2031

# Usage: apt_inventory_refuses_renewal [<zsh-preamble>]
apt_inventory_refuses_renewal() {
  run run_apt_keys_zsh "${1:-}
    update-apt --yes"
  [ "$status" -eq 1 ] || { printf '%s\n' "$output" >&2; false; }
  [ ! -s "$APT_KEY_CURL_LOG" ]
  [ -z "$(install_calls)" ]
  [ "$(cat "$APT_KEY_KEYRING")" = 'fixture old-valid' ]
  assert_no_key_workspace
}

@test "sys APT key scope: a comma-separated foreign consumer blocks renewal" {
  printf 'deb [signed-by=%s,%s] https://apt.example.invalid stable main\n' \
    "$APT_KEY_KEYRING" "$APT_KEY_ROOT/keyrings/other.gpg" \
    > "$APT_KEY_ROOT/sources.list.d/other.list"
  apt_inventory_refuses_renewal
}

@test "sys APT key scope: a multi-valued deb822 foreign consumer blocks renewal" {
  printf 'Types: deb\nURIs: https://apt.example.invalid\nSuites: stable\nSigned-By: %s %s\n' \
    "$APT_KEY_ROOT/keyrings/other.gpg" "$APT_KEY_KEYRING" \
    > "$APT_KEY_ROOT/sources.list.d/other.sources"
  apt_inventory_refuses_renewal
}

@test "sys APT key scope: a caller's IFS cannot hide a foreign consumer" {
  rm -- "$APT_KEY_SOURCE"
  printf 'Types: deb\nURIs: https://cli.github.com/packages\nSuites: stable\nSigned-By: %s\n' \
    "$APT_KEY_KEYRING" > "$APT_KEY_ROOT/sources.list.d/github.sources"
  printf 'Types: deb deb-src\nURIs: https://apt.example.invalid\nSuites: stable\nSigned-By: %s\n' \
    "$APT_KEY_KEYRING" > "$APT_KEY_ROOT/sources.list.d/other.sources"
  apt_inventory_refuses_renewal "IFS=\$'\n'"
  [[ "$output" == *"Its keyring is shared with another publisher's repository"* ]]
}

@test "sys APT key scope: an unreadable source prevents automatic renewal" {
  printf 'deb [signed-by=%s] https://apt.example.invalid stable main\n' \
    "$APT_KEY_KEYRING" > "$APT_KEY_ROOT/sources.list.d/other.list"
  chmod -- 000 "$APT_KEY_ROOT/sources.list.d/other.list"
  apt_inventory_refuses_renewal
}

@test "sys APT key scope: an oversized source prevents automatic renewal" {
  printf 'deb [signed-by=%s] https://apt.example.invalid stable main\n' \
    "$APT_KEY_KEYRING" > "$APT_KEY_ROOT/sources.list.d/other.list"
  make_sized_file "$APT_KEY_ROOT/sources.list.d/other.list" 1048577
  apt_inventory_refuses_renewal
}

@test "sys APT key scope: a truncated source-file inventory prevents renewal" {
  local index
  for (( index=0; index<256; index++ )); do
    printf '# fixture\n' > "$APT_KEY_ROOT/sources.list.d/zz-fixture-$index.list"
  done
  apt_inventory_refuses_renewal
}

@test "sys APT key scope: a truncated source-entry inventory prevents renewal" {
  local index
  for (( index=0; index<2049; index++ )); do
    printf 'deb https://apt.example.invalid stable main\n'
  done > "$APT_KEY_ROOT/sources.list.d/zz-many.list"
  apt_inventory_refuses_renewal
}

@test "sys APT key scope: tab-separated deb822 Types include the binary source" {
  rm -- "$APT_KEY_SOURCE"
  printf 'Types: deb-src\tdeb\nURIs: https://cli.github.com/packages\nSuites: stable\nSigned-By: %s\n' \
    "$APT_KEY_KEYRING" > "$APT_KEY_ROOT/sources.list.d/github.sources"
  run run_apt_keys_zsh 'update-apt --yes'
  [ "$status" -eq 0 ] || { printf '%s\n' "$output" >&2; false; }
  [ "$(cat "$APT_KEY_KEYRING")" = $'binary\nold-expired new-ghcli' ]
  [ "$(cat "$APT_KEY_CURL_LOG")" = "$(expected_curl_call)" ]
  assert_no_key_workspace
}

@test "sys APT key scope: an unreadable source directory prevents renewal" {
  mv -- "$APT_KEY_SOURCE" "$APT_KEY_ROOT/sources.list"
  printf 'deb [signed-by=%s] https://apt.example.invalid stable main\n' \
    "$APT_KEY_KEYRING" > "$APT_KEY_ROOT/sources.list.d/other.list"
  chmod -- 000 "$APT_KEY_ROOT/sources.list.d"
  apt_inventory_refuses_renewal
}

@test "sys APT key scope: a complete same-publisher consumer still permits renewal" {
  printf 'fixture other key\n' > "$APT_KEY_ROOT/keyrings/other.gpg"
  chmod -- 644 "$APT_KEY_ROOT/keyrings/other.gpg"
  printf 'deb [signed-by=%s,%s] https://cli.github.com/packages other main\n' \
    "$APT_KEY_KEYRING" "$APT_KEY_ROOT/keyrings/other.gpg" \
    > "$APT_KEY_ROOT/sources.list.d/other.list"
  run run_apt_keys_zsh 'update-apt --yes'
  [ "$status" -eq 0 ] || { printf '%s\n' "$output" >&2; false; }
  [ "$(cat "$APT_KEY_KEYRING")" = $'binary\nold-expired new-ghcli' ]
  assert_no_key_workspace
}

apt_settlement_interrupt_case() {
  export APT_SETTLEMENT_INTERRUPT="$1"
  cp "$APT_KEY_KEYRING" "$HOME/previous-keyring"
  printf 'new key pending verification\n' > "$APT_KEY_KEYRING"
  # A pending record names the keyring ZDX installed: its identity and digest.
  APT_SETTLEMENT_IDENTITY=$(file_identity "$APT_KEY_KEYRING")
  APT_SETTLEMENT_DIGEST=$(sha256_file "$APT_KEY_KEYRING")
  export APT_SETTLEMENT_IDENTITY APT_SETTLEMENT_DIGEST
  run run_apt_keys_zsh '
    local -a privilege_prefix=(sudo -n) apt_key_renewed=()
    local -A apt_key_context=(install "$TEST_MOCK_BIN/install") apt_key_outcomes=()
    local -a apt_key_pending=("GitHub CLI"$'"'"'\t'"'"'"$APT_KEY_KEYRING"$'"'"'\t'"'"'"$HOME/previous-keyring"$'"'"'\t'"'"'"0644"$'"'"'\t'"'"'"7F38BBB59D064DBCB3D84D725612B36462313325"$'"'"'\t'"'"'"$APT_KEY_REPOSITORY"$'"'"'\t'"'"'"$APT_SETTLEMENT_IDENTITY"$'"'"'\t'"'"'"$APT_SETTLEMENT_DIGEST")
    _sys_apt_key_settle "$APT_SETTLEMENT_INTERRUPT" \
      "Get:2 $APT_KEY_REPOSITORY InRelease [3917 B]" || return
    (( ${#apt_key_renewed} == 0 && ${#apt_key_pending} == 0 )) || return 91
  '
  [ "$status" -eq 0 ] || { printf '%s\n' "$output" >&2; false; }
  cmp "$HOME/previous-keyring" "$APT_KEY_KEYRING"
  [[ "$output" != *'Renewed the'* ]]
  [ -n "$(install_calls)" ]
}

@test "sys APT key scope: interrupted verification 130 restores the prior key despite Get output" {
  apt_settlement_interrupt_case 130
}

@test "sys APT key scope: interrupted verification 143 restores the prior key despite Get output" {
  apt_settlement_interrupt_case 143
}

# APT signing-key renewal for known repositories. APT, curl, gpg, sudo, and
# install are mocks; the APT layout (sources and keyrings) lives in the
# sandbox, owned by the test user in place of root.

setup() {
  load test_helper
  skip_on_darwin "APT and its signing keyrings exist only on Debian-based Linux"

  export APT_KEY_ROOT="$TEST_TEMP_DIR/apt"
  export APT_KEY_LOG="$TEST_TEMP_DIR/apt-key.log"
  export APT_KEY_CURL_LOG="$TEST_TEMP_DIR/apt-key-curl.log"
  export APT_KEY_GPG_LOG="$TEST_TEMP_DIR/apt-key-gpg.log"
  export APT_KEY_FAILURE_FILE="$TEST_TEMP_DIR/apt-update.out"
  export APT_KEY_DOWNLOAD="$TEST_TEMP_DIR/download.key"
  export APT_KEY_KEYRING="$APT_KEY_ROOT/keyrings/githubcli-archive-keyring.gpg"
  export APT_KEY_SOURCE="$APT_KEY_ROOT/sources.list.d/github-cli.list"
  export APT_KEY_REPOSITORY="https://cli.github.com/packages stable"
  export APT_KEY_ACCEPT_MARKER="new-ghcli"
  export APT_KEY_CURL_STATUS=0
  export MOCK_SUDO_ALLOW="apt-key-env,install"
  : > "$APT_KEY_LOG"
  : > "$APT_KEY_CURL_LOG"
  : > "$APT_KEY_GPG_LOG"

  mkdir -p "$APT_KEY_ROOT/sources.list.d" "$APT_KEY_ROOT/keyrings"
  chmod -- 755 "$APT_KEY_ROOT" "$APT_KEY_ROOT/sources.list.d" \
    "$APT_KEY_ROOT/keyrings"
  # A keyring whose old key is still valid: APT asks for a newer key.
  printf 'fixture old-valid\n' > "$APT_KEY_KEYRING"
  chmod -- 644 "$APT_KEY_KEYRING"
  printf 'deb [arch=amd64 signed-by=%s] https://cli.github.com/packages stable main\n' \
    "$APT_KEY_KEYRING" > "$APT_KEY_SOURCE"
  printf '%s\n' '-----BEGIN PGP PUBLIC KEY BLOCK-----' \
    'old-expired new-ghcli' '-----END PGP PUBLIC KEY BLOCK-----' \
    > "$APT_KEY_DOWNLOAD"
  cat > "$APT_KEY_FAILURE_FILE" <<'EOF'
Hit:1 http://archive.ubuntu.com/ubuntu noble InRelease
Get:2 https://cli.github.com/packages stable InRelease [3917 B]
Err:2 https://cli.github.com/packages stable InRelease
  The following signatures couldn't be verified because the public key is not available: NO_PUBKEY 5612B36462313325
Reading package lists... Done
W: GPG error: https://cli.github.com/packages stable InRelease: The following signatures couldn't be verified because the public key is not available: NO_PUBKEY 5612B36462313325
E: The repository 'https://cli.github.com/packages stable InRelease' is not signed.
EOF

  # APT verifies the repository only when its keyring holds the marker.
  cat > "$TEST_MOCK_BIN/apt-key-env" <<'EOF'
#!/usr/bin/env bash
set -u
[[ "$HOME" == "$TEST_TEMP_DIR/home" && "$APT_KEY_ROOT" == "$TEST_TEMP_DIR/apt" \
  && "$TMPDIR" == "$TEST_TEMP_DIR/tmpdir" && ! -L "$HOME" && ! -L "$APT_KEY_ROOT" \
  && ! -L "$TMPDIR" ]] || exit 98
[[ "$APT_KEY_LOG" == "$TEST_TEMP_DIR/apt-key.log" ]] || exit 98
[[ "${1:-}" == -i ]] || exit 97
shift
while [[ "${1:-}" == *=* ]]; do shift; done
[[ "${1:-}" == apt-get ]] || exit 97
shift
if IFS= read -r unexpected_input; then exit 98; fi
if [[ " $* " == *" -s "* ]]; then
  printf 'simulate\n' >> "$APT_KEY_LOG"
  printf 'Inst example [1.0] (1.1 stable [amd64])\n'
  exit 0
fi
case " $* " in
  *" update --error-on=any "*)
    printf 'update\n' >> "$APT_KEY_LOG"
    if [[ -n "${APT_KEY_ACCEPT_MARKER:-}" ]] \
      && grep -q -- "$APT_KEY_ACCEPT_MARKER" "$APT_KEY_KEYRING" 2>/dev/null; then
      printf 'Hit:1 http://archive.ubuntu.com/ubuntu noble InRelease\n'
      printf 'Get:2 %s InRelease [3917 B]\n' "$APT_KEY_REPOSITORY"
      printf 'Reading package lists... Done\n'
      exit 0
    fi
    cat "$APT_KEY_FAILURE_FILE"
    exit 100
    ;;
  *" full-upgrade "*)
    printf 'full-upgrade\n' >> "$APT_KEY_LOG"
    printf '1 upgraded, 0 newly installed, 0 to remove and 0 not upgraded.\n'
    ;;
  *" autoremove "*)
    printf 'autoremove\n' >> "$APT_KEY_LOG"
    printf '0 upgraded, 0 newly installed, 0 to remove and 0 not upgraded.\n'
    ;;
  *) exit 97 ;;
esac
exit 0
EOF
  chmod +x "$TEST_MOCK_BIN/apt-key-env"

  cat > "$TEST_MOCK_BIN/curl" <<'EOF'
#!/usr/bin/env bash
[[ "$HOME" == "$TEST_TEMP_DIR/home" && "$APT_KEY_ROOT" == "$TEST_TEMP_DIR/apt" \
  && "$TMPDIR" == "$TEST_TEMP_DIR/tmpdir" && ! -L "$HOME" && ! -L "$APT_KEY_ROOT" \
  && ! -L "$TMPDIR" ]] || exit 98
[[ "$APT_KEY_CURL_LOG" == "$TEST_TEMP_DIR/apt-key-curl.log"   && "$APT_KEY_DOWNLOAD" == "$TEST_TEMP_DIR/download.key"   && -f "$APT_KEY_DOWNLOAD" && ! -L "$APT_KEY_DOWNLOAD" ]] || exit 98
{ printf 'curl'; printf ' %s' "$@"; printf '\n'; } >> "$APT_KEY_CURL_LOG"
if [[ "${APT_KEY_CURL_STATUS:-0}" != 0 ]]; then
  printf 'curl: (22) The requested URL returned error: 404\n' >&2
  exit "$APT_KEY_CURL_STATUS"
fi
cat -- "$APT_KEY_DOWNLOAD"
EOF
  chmod +x "$TEST_MOCK_BIN/curl"

  # gpg lists the keys named by markers in a fixture file, with the colon
  # records of the real GitHub CLI keyring, and models --dearmor.
  cat > "$TEST_MOCK_BIN/gpg" <<'EOF'
#!/usr/bin/env bash
set -u
[[ "$HOME" == "$TEST_TEMP_DIR/home" && "$APT_KEY_ROOT" == "$TEST_TEMP_DIR/apt" \
  && "$TMPDIR" == "$TEST_TEMP_DIR/tmpdir" && ! -L "$HOME" && ! -L "$APT_KEY_ROOT" \
  && ! -L "$TMPDIR" ]] || exit 98
[[ "$APT_KEY_GPG_LOG" == "$TEST_TEMP_DIR/apt-key-gpg.log" ]] || exit 98
{ printf 'gpg'; printf ' %s' "$@"; printf '\n'; } >> "$APT_KEY_GPG_LOG"
mode="" output="" homedir=""
args=("$@")
for (( index = 0; index < ${#args[@]}; index++ )); do
  case "${args[index]}" in
    --show-keys) mode=show ;;
    --dearmor) mode=dearmor ;;
    --output) output="${args[index + 1]}" ;;
    --homedir) homedir="${args[index + 1]}" ;;
  esac
done
[[ -d "$homedir" && "$homedir" != "$HOME/.gnupg" ]] || exit 96
file="${args[${#args[@]} - 1]}"
[[ -f "$file" && ! -L "$file" && "$file" == "$TEST_TEMP_DIR/"* ]] || exit 98
file_parent=$(cd -P -- "${file%/*}" && pwd -P) || exit 98
home_parent=$(cd -P -- "$homedir" && pwd -P) || exit 98
[[ "$file_parent" == "$TEST_TEMP_DIR/"* && "$home_parent" == "$TMPDIR/"* ]] || exit 98
if [[ -n "$output" ]]; then
  [[ "$output" == "$TMPDIR/"* && ! -L "$output" ]] || exit 98
  output_parent=$(cd -P -- "${output%/*}" && pwd -P) || exit 98
  [[ "$output_parent" == "$TMPDIR/"* ]] || exit 98
fi
content=$(cat -- "$file") || exit 2
case "$mode" in
  show)
    found=0
    if [[ "$content" == *old-expired* ]]; then
      printf '%s\n' \
        'pub:e:4096:1:23F3D4EA75716059:1662463626:1788612228::-:::sc::::::23::0:' \
        'fpr:::::::::2C6106201985B60E6C7AC87323F3D4EA75716059:' \
        'uid:e::::1725540228::8112F49127753770F34E73A49614E0AFC050A705::GitHub CLI <opensource+cli@github.com>::::::::::0:' \
        'sub:e:4096:1:E5FAF19590714157:1662463626:1788612228:::::e::::::23:' \
        'fpr:::::::::5700BAB26C8DE75F3EE323FEE5FAF19590714157:'
      found=1
    fi
    if [[ "$content" == *old-valid* ]]; then
      printf '%s\n' \
        'pub:-:4096:1:23F3D4EA75716059:1662463626:::-:::scESC::::::23::0:' \
        'fpr:::::::::2C6106201985B60E6C7AC87323F3D4EA75716059:'
      found=1
    fi
    if [[ "$content" == *new-ghcli* || "$content" == *fake-ghcli* ]]; then
      printf '%s\n' \
        'pub:-:4096:1:5612B36462313325:1775559160:::-:::scESC::::::23::0:' \
        'fpr:::::::::7F38BBB59D064DBCB3D84D725612B36462313325:' \
        'uid:-::::1775559160::8112F49127753770F34E73A49614E0AFC050A705::GitHub CLI <opensource+cli@github.com>::::::::::0:' \
        'sub:-:4096:1:F4CAB2C46C97E579:1775559160::::::e::::::23:' \
        'fpr:::::::::B84252FAAA164D9EBEA2E2C1F4CAB2C46C97E579:'
      found=1
    fi
    if [[ "$content" == *other-publisher* ]]; then
      printf '%s\n' \
        'pub:-:4096:1:9999000011112222:1775559160:::-:::scESC::::::23::0:' \
        'fpr:::::::::AAAABBBBCCCCDDDDEEEEFFFF9999000011112222:'
      found=1
    fi
    (( found )) || { printf 'gpg: no valid OpenPGP data found.\n' >&2; exit 2; }
    ;;
  dearmor)
    [[ -n "$output" ]] || exit 97
    { printf 'binary\n'; grep -v -- '-----' "$file"; } > "$output"
    ;;
  *) exit 97 ;;
esac
EOF
  chmod +x "$TEST_MOCK_BIN/gpg"

  # Copy only the fixture's exact announced install argv inside its private tree.
  cat > "$TEST_MOCK_BIN/install" <<'EOF'
#!/usr/bin/env bash
set -u
[[ "$HOME" == "$TEST_TEMP_DIR/home" && "$APT_KEY_ROOT" == "$TEST_TEMP_DIR/apt" \
  && "$TMPDIR" == "$TEST_TEMP_DIR/tmpdir" && ! -L "$HOME" && ! -L "$APT_KEY_ROOT" \
  && ! -L "$TMPDIR" ]] || exit 98
[[ $# == 8 && "$1" == -m && "$2" == 0644 && "$3" == -o && "$4" == 0 \
  && "$5" == -g && "$6" == 0 ]] || exit 98
source_file="$7" destination="$8"
[[ "$source_file" == "$TEST_TEMP_DIR/"* && -f "$source_file" && ! -L "$source_file" \
  && "$destination" == "$APT_KEY_ROOT/keyrings/"* && -f "$destination" \
  && ! -L "$destination" ]] || exit 98
source_parent=$(cd -P -- "${source_file%/*}" && pwd -P) || exit 98
destination_parent=$(cd -P -- "${destination%/*}" && pwd -P) || exit 98
[[ "$source_parent" == "$TEST_TEMP_DIR/"* \
  && "$destination_parent" == "$APT_KEY_ROOT/keyrings" ]] || exit 98
command cp -- "$source_file" "$destination" || exit
command chmod -- 0644 "$destination"
EOF
  chmod -- 700 "$TEST_MOCK_BIN/install"
}

teardown() {
  cleanup_sandbox
}

run_apt_keys_zsh() {
  run_zsh '
    export TZ=UTC
    source "$TEST_SUITE_ROOT/functions/sys-menu.zsh" || exit 98
    _SYS_PRIVILEGE_NONINTERACTIVE=1
    _sys_has_capability() { [[ "$1" == "package:apt" ]]; }
    _sys_update_resolve_trusted_program() {
      case "$1" in
        env) REPLY="$TEST_MOCK_BIN/apt-key-env" ;;
        gpg|curl|install) REPLY="$TEST_MOCK_BIN/$1" ;;
        *) return 1 ;;
      esac
    }
    _sys_run_with_timeout() { shift; "$@"; }
    _sys_apt_plan_blocker() { REPLY=""; }
    _sys_resolve_privilege_prefix() { reply=(sudo -n); }
    # update-apt fixes PATH. Keep the test executable at that boundary and
    # fail the test if a bare sudo call ever reaches the shadow function.
    command() {
      if [[ "$1" == sudo ]]; then
        shift
        "$TEST_MOCK_BIN/sudo" "$@"
      else
        builtin command "$@"
      fi
    }
    sudo() { return 96; }
    _sys_apt_dpkg_state_clean() { return 0; }
    _sys_apt_report_reboot_requirement() { REPLY=""; }
    _sys_apt_key_layout() {
      reply=("$APT_KEY_ROOT/sources.list" "$APT_KEY_ROOT/sources.list.d"
        "$EUID" "$APT_KEY_ROOT/keyrings")
    }
    '"$1"'
  '
}

expected_curl_call() {
  printf '%s' 'curl -q --silent --show-error --fail --location' \
    ' --max-redirs 5 --proto =https --proto-redir =https --tlsv1.2' \
    ' --connect-timeout 10 --max-time 30 --max-filesize 1048576' \
    ' --output - -- https://cli.github.com/packages/githubcli-archive-keyring.gpg'
}

# The privileged install calls recorded by the sudo mock.
install_calls() {
  grep -F -- "$TEST_MOCK_BIN/install " "$MOCK_SUDO_LOG" || true
}

assert_no_key_workspace() {
  local leftover
  for leftover in "$TMPDIR"/zdx-sys-apt-key.*; do
    [[ ! -e "$leftover" ]] || return 1
  done
}

@test "sys APT keys: a reported missing key of a known repository is renewed and verified by one retry" {
  run run_apt_keys_zsh 'update-apt --yes'

  [ "$status" -eq 0 ]
  [ "$(cat "$APT_KEY_LOG")" = $'simulate\nupdate\nupdate\nfull-upgrade\nautoremove' ]
  [ "$(cat "$APT_KEY_CURL_LOG")" = "$(expected_curl_call)" ]
  [[ "$output" == *"APT reported a missing or expired signing key for 1 known repository."* ]]
  [[ "$output" == *"Renewing the GitHub CLI signing key"* ]]
  [[ "$output" == *"  Repository:        https://cli.github.com/packages stable"$'\n'* ]]
  [[ "$output" == *"Source file:"*"$APT_KEY_SOURCE"* ]]
  [[ "$output" == *"Keyring:"*"$APT_KEY_KEYRING"* ]]
  [[ "$output" == *"Key URL:"*"https://cli.github.com/packages/githubcli-archive-keyring.gpg"* ]]
  [[ "$output" == *"Current keys:"*"2C61 0620 … 7571 6059 (valid, no expiry)"* ]]
  [[ "$output" == *"Requested key:"*"5612B36462313325"* ]]
  [[ "$output" == *"New key:"*"7F38 BBB5 … 6231 3325"* ]]
  [[ "$output" == *"Retrying the APT index update once to verify the renewed key."* ]]
  [[ "$output" == *"✔ Renewed the GitHub CLI signing key (7F38 BBB5 … 6231 3325)"* ]]
  [[ "$output" == *"APT update plan completed: 1 upgraded, 0 newly installed, 0 removed, GitHub CLI key renewed."* ]]
  [[ "$output" != *"APT index update failed"* ]]
  # The armored download was converted for the binary .gpg keyring.
  [ "$(cat "$APT_KEY_KEYRING")" = $'binary\nold-expired new-ghcli' ]
  [ "$(file_mode "$APT_KEY_KEYRING")" = 644 ]
  grep -Fq -- '--dearmor' "$APT_KEY_GPG_LOG"
  # The exact announced privileged argv, with the private staged file.
  [ "$(install_calls | wc -l)" -eq 1 ]
  local install_call
  install_call=$(install_calls)
  [[ "$install_call" == "sudo -n $TEST_MOCK_BIN/install -m 0644 -o 0 -g 0 $TMPDIR/zdx-sys-apt-key."??????"/1/githubcli-archive-keyring.gpg $APT_KEY_KEYRING" ]]
  [[ "$output" == *"Privileged operation: ${install_call}"* ]]
  assert_no_key_workspace
}

@test "sys APT keys: an expired dedicated keyring is renewed before the index update" {
  printf 'fixture old-expired\n' > "$APT_KEY_KEYRING"
  # A second suite shares the keyring; both are verified together.
  printf 'deb [signed-by=%s] https://cli.github.com/packages unstable main\n' \
    "$APT_KEY_KEYRING" >> "$APT_KEY_SOURCE"
  run run_apt_keys_zsh 'update-apt --yes'

  [ "$status" -eq 0 ]
  # The first refresh already verifies the renewed key; there is no retry.
  [ "$(cat "$APT_KEY_LOG")" = $'simulate\nupdate\nfull-upgrade\nautoremove' ]
  [[ "$output" == *"Renew key:"*"GitHub CLI (expired 2026-09-05): $APT_KEY_KEYRING"* ]]
  [[ "$output" == *"Current keys:"*"2C61 0620 … 7571 6059 (expired 2026-09-05)"* ]]
  [[ "$output" != *"Requested key:"* ]]
  [[ "$output" == *"  Repository:        https://cli.github.com/packages stable and 1 more"$'\n'* ]]
  [[ "$output" == *"New key:"*"7F38 BBB5 … 6231 3325"* ]]
  [[ "$output" != *"Retrying the APT index update"* ]]
  [[ "$output" == *"✔ Renewed the GitHub CLI signing key (7F38 BBB5 … 6231 3325)"* ]]
  [ "$(cat "$APT_KEY_CURL_LOG")" = "$(expected_curl_call)" ]
  [ "$(cat "$APT_KEY_KEYRING")" = $'binary\nold-expired new-ghcli' ]
  [ "$(install_calls | wc -l)" -eq 1 ]
  assert_no_key_workspace
}

@test "sys APT keys: a download without the requested key ID is refused before installation" {
  printf '%s\n' '-----BEGIN PGP PUBLIC KEY BLOCK-----' 'other-publisher' \
    '-----END PGP PUBLIC KEY BLOCK-----' > "$APT_KEY_DOWNLOAD"
  run run_apt_keys_zsh 'update-apt --yes'

  [ "$status" -eq 1 ]
  [ "$(cat "$APT_KEY_LOG")" = $'simulate\nupdate' ]
  [ -z "$(install_calls)" ]
  [ "$(cat "$APT_KEY_KEYRING")" = "fixture old-valid" ]
  [[ "$output" == *"does not contain a valid signing key 5612B36462313325"* ]]
  [[ "$output" == *"APT index update failed."* ]]
  [[ "$output" == *"This is a problem with the repository's signing key, not with ZDX: https://cli.github.com/packages stable ($APT_KEY_SOURCE) needs key 5612B36462313325."* ]]
  [[ "$output" == *"ZDX could not renew it: the key at https://cli.github.com/packages/githubcli-archive-keyring.gpg does not contain a valid signing key 5612B36462313325."* ]]
  [[ "$output" == *"Install the publisher's current key from its official instructions: sudo install -m 0644 -o 0 -g 0 <downloaded-key> $APT_KEY_KEYRING"* ]]
  [[ "$output" == *"Or disable the source: sudo mv $APT_KEY_SOURCE $APT_KEY_SOURCE.disabled"* ]]
  [[ "$output" == *"After fixing the cause, run: sys-menu update-apt"* ]]
  [[ "$output" != *"Renewed the GitHub CLI signing key"* ]]
  assert_no_key_workspace
}

@test "sys APT keys: a failed download leaves the keyring untouched" {
  export APT_KEY_CURL_STATUS=22
  run run_apt_keys_zsh 'update-apt --yes'

  [ "$status" -eq 1 ]
  [ -z "$(install_calls)" ]
  [ "$(cat "$APT_KEY_KEYRING")" = "fixture old-valid" ]
  [[ "$output" == *"ZDX could not renew it: downloading https://cli.github.com/packages/githubcli-archive-keyring.gpg failed ((22) The requested URL returned error: 404)."* ]]
  assert_no_key_workspace
}

@test "sys APT keys: the previous keyring is restored when APT still rejects the repository" {
  printf '%s\n' '-----BEGIN PGP PUBLIC KEY BLOCK-----' 'fake-ghcli' \
    '-----END PGP PUBLIC KEY BLOCK-----' > "$APT_KEY_DOWNLOAD"
  run run_apt_keys_zsh 'update-apt --yes'

  [ "$status" -eq 1 ]
  [ "$(cat "$APT_KEY_LOG")" = $'simulate\nupdate\nupdate' ]
  [ "$(cat "$APT_KEY_KEYRING")" = "fixture old-valid" ]
  [ "$(file_mode "$APT_KEY_KEYRING")" = 644 ]
  [ "$(install_calls | wc -l)" -eq 2 ]
  [[ "$(install_calls | sed -n 2p)" == "sudo -n $TEST_MOCK_BIN/install -m 0644 -o 0 -g 0 $TMPDIR/zdx-sys-apt-key."??????"/1/previous $APT_KEY_KEYRING" ]]
  [[ "$output" == *"APT still cannot verify GitHub CLI with the downloaded key; the previous keyring was restored."* ]]
  [[ "$output" == *"ZDX could not renew it: APT still could not verify it with the key from its publisher, so ZDX restored the previous keyring."* ]]
  [[ "$output" != *"✔ Renewed the GitHub CLI signing key"* ]]
  [[ "$output" == *"APT index update failed."* ]]
  assert_no_key_workspace
}

@test "sys APT keys: a source disabled with any word APT accepts is never renewed" {
  local word
  rm -- "$APT_KEY_SOURCE"
  printf 'fixture old-expired\n' > "$APT_KEY_KEYRING"
  export APT_KEY_ACCEPT_MARKER="old-expired"
  for word in off Without disable perhaps; do
    printf 'Enabled: %s\nTypes: deb\nURIs: https://cli.github.com/packages\nSuites: stable\nSigned-By: %s\n' \
      "$word" "$APT_KEY_KEYRING" > "$APT_KEY_ROOT/sources.list.d/github.sources"
    run run_apt_keys_zsh 'update-apt --yes'
    [ "$status" -eq 0 ]
    # APT reads an unknown word as enabled.
    [[ "$word" != perhaps ]] || break
    [ ! -s "$APT_KEY_CURL_LOG" ]
    [ "$(cat "$APT_KEY_KEYRING")" = "fixture old-expired" ]
  done
  [ "$(cat "$APT_KEY_KEYRING")" = $'binary\nold-expired new-ghcli' ]
}

# Renews the expired keyring before the only refresh, which fetches the
# repository and then fails with the given APT output lines.
apt_failed_verification() {
  : > "$APT_KEY_LOG"
  printf 'fixture old-expired\n' > "$APT_KEY_KEYRING"
  { printf 'Get:2 %s InRelease [3917 B]\n' "$APT_KEY_REPOSITORY"
    printf '%s\n' "$@"; } > "$APT_KEY_FAILURE_FILE"
  export APT_KEY_ACCEPT_MARKER=""
  run run_apt_keys_zsh 'update-apt --yes'
  [ "$status" -eq 1 ] || { printf '%s\n' "$output" >&2; false; }
  [ "$(cat "$APT_KEY_LOG")" = $'simulate\nupdate' ]
  [[ "$output" == *"APT index update failed."* ]]
}

@test "sys APT keys: a rejected Release file restores the previous keyring and is diagnosed" {
  apt_failed_verification \
    'E: Release file for https://cli.github.com/packages/dists/stable/InRelease is expired (invalid since 2d 3h 15min 12s). Updates for this repository will not be applied.'
  [ "$(cat "$APT_KEY_KEYRING")" = "fixture old-expired" ]
  [[ "$output" != *"Renewed the GitHub CLI signing key"* ]]
  [[ "$output" == *"the previous keyring was restored."* ]]
  [[ "$output" == *"https://cli.github.com/packages stable"*"release file expired"* ]]

  apt_failed_verification \
    'E: Release file for https://cli.github.com/packages/dists/stable/InRelease is not valid yet (invalid for another 3h 15min 12s). Updates for this repository will not be applied.'
  [ "$(cat "$APT_KEY_KEYRING")" = "fixture old-expired" ]
  [[ "$output" == *"https://cli.github.com/packages stable"*"release file not valid yet"* ]]

  apt_failed_verification \
    "N: Repository 'http://archive.ubuntu.com/ubuntu noble InRelease' changed its 'Version' value from '24.04' to '24.10'" \
    "E: Repository 'https://cli.github.com/packages stable InRelease' changed its 'Origin' value from 'gh' to 'other'"
  [ "$(cat "$APT_KEY_KEYRING")" = "fixture old-expired" ]
  [[ "$output" == *"1 repository could not be refreshed"* ]]
  [[ "$output" == *"https://cli.github.com/packages stable"*"release metadata changed"* ]]
}

@test "sys APT keys: a failure that names no repository restores the previous keyring" {
  local problem
  for problem in '' 'E: Sub-process returned an error code'; do
    apt_failed_verification ${problem:+"$problem"} \
      'E: Some index files failed to download. They have been ignored, or old ones used instead.'
    [ "$(cat "$APT_KEY_KEYRING")" = "fixture old-expired" ]
    [[ "$output" != *"Renewed the GitHub CLI signing key"* ]]
    [[ "$output" == *"the previous keyring was restored."* ]]
  done
}

@test "sys APT keys: a failure of another repository keeps the verified key" {
  apt_failed_verification \
    'Err:3 https://cli.github.com/packages-next stable InRelease' \
    '  404  Not Found [IP: 192.0.2.1 443]' \
    'E: Failed to fetch https://cli.github.com/packages-next/dists/stable/InRelease  404  Not Found [IP: 192.0.2.1 443]' \
    'E: Some index files failed to download. They have been ignored, or old ones used instead.'
  [ "$(cat "$APT_KEY_KEYRING")" = $'binary\nold-expired new-ghcli' ]
  [[ "$output" == *"✔ Renewed the GitHub CLI signing key (7F38 BBB5 … 6231 3325)"* ]]

  # APT keeps old indexes with a mere warning, so its Err: line decides too.
  apt_failed_verification \
    "Err:2 $APT_KEY_REPOSITORY InRelease" \
    'Err:3 https://apt.example.invalid stable Release' \
    '  404  Not Found [IP: 192.0.2.1 443]' \
    "E: The repository 'https://apt.example.invalid stable Release' does not have a Release file."
  [ "$(cat "$APT_KEY_KEYRING")" = "fixture old-expired" ]
  [[ "$output" == *"the previous keyring was restored."* ]]
}

@test "sys APT keys: a failure of another suite at the same address keeps the verified key" {
  local problem
  for problem in \
    "E: The repository 'https://cli.github.com/packages unstable Release' does not have a Release file." \
    "E: The repository 'https://cli.github.com/packages/ unstable Release' does not have a Release file." \
    'E: Failed to fetch https://cli.github.com/packages/dists/unstable/InRelease  404  Not Found [IP: 192.0.2.1 443]'; do
    apt_failed_verification \
      'Err:3 https://cli.github.com/packages unstable Release' \
      '  404  Not Found [IP: 192.0.2.1 443]' "$problem"
    [ "$(cat "$APT_KEY_KEYRING")" = $'binary\nold-expired new-ghcli' ]
    [[ "$output" == *"✔ Renewed the GitHub CLI signing key (7F38 BBB5 … 6231 3325)"* ]]
  done

  # The address alone does not tell which of its suites failed.
  apt_failed_verification \
    'E: Failed to fetch https://cli.github.com/packages/InRelease  404  Not Found [IP: 192.0.2.1 443]'
  [ "$(cat "$APT_KEY_KEYRING")" = "fixture old-expired" ]
  [[ "$output" == *"the previous keyring was restored."* ]]
}

@test "sys APT keys: an unknown repository gets plain guidance and no download" {
  printf 'fixture unknown\n' > "$APT_KEY_ROOT/keyrings/example.gpg"
  printf 'deb [signed-by=%s] https://apt.example.org/debian stable main\n' \
    "$APT_KEY_ROOT/keyrings/example.gpg" \
    > "$APT_KEY_ROOT/sources.list.d/example.list"
  cat > "$APT_KEY_FAILURE_FILE" <<'EOF'
Err:3 https://apt.example.org/debian stable InRelease
  The following signatures couldn't be verified because the public key is not available: NO_PUBKEY 0123456789ABCDEF
E: The repository 'https://apt.example.org/debian stable InRelease' is not signed.
EOF
  run run_apt_keys_zsh 'update-apt --yes'

  [ "$status" -eq 1 ]
  [ ! -s "$APT_KEY_CURL_LOG" ]
  [ -z "$(install_calls)" ]
  [ "$(cat "$APT_KEY_LOG")" = $'simulate\nupdate' ]
  [[ "$output" == *"APT index update failed."* ]]
  [[ "$output" == *"This is a problem with the repository's signing key, not with ZDX: https://apt.example.org/debian stable ($APT_KEY_ROOT/sources.list.d/example.list) needs key 0123456789ABCDEF."* ]]
  [[ "$output" == *"ZDX renews keys automatically only for GitHub CLI, Google Cloud SDK, Charm, Docker, HashiCorp, Microsoft, NodeSource, and Google Chrome."* ]]
  [[ "$output" == *"sudo install -m 0644 -o 0 -g 0 <downloaded-key> $APT_KEY_ROOT/keyrings/example.gpg"* ]]
  [[ "$output" == *"Or disable the source: sudo mv $APT_KEY_ROOT/sources.list.d/example.list $APT_KEY_ROOT/sources.list.d/example.list.disabled"* ]]
  [[ "$output" != *"Renewing the"* ]]
}

@test "sys APT keys: an inline deb822 key and global trust are never changed" {
  rm -f "$APT_KEY_SOURCE"
  cat > "$APT_KEY_ROOT/sources.list.d/github-cli.sources" <<'EOF'
Types: deb
URIs: https://cli.github.com/packages/
Suites: stable
Components: main
Signed-By: -----BEGIN PGP PUBLIC KEY BLOCK-----
 .
 mQINBGYo2OYBEADVRjI+o29u9izslaVr0Xqj8hpmo
 -----END PGP PUBLIC KEY BLOCK-----
EOF
  run run_apt_keys_zsh 'update-apt --yes'

  [ "$status" -eq 1 ]
  [ ! -s "$APT_KEY_CURL_LOG" ]
  [ -z "$(install_calls)" ]
  [[ "$output" == *"Its key is embedded in the source file, and ZDX renews only dedicated keyrings of GitHub CLI,"* ]]
  [[ "$output" == *"Install the publisher's current key from its official instructions, as its documentation describes."* ]]
  [[ "$output" == *"Or disable the source: sudo mv $APT_KEY_ROOT/sources.list.d/github-cli.sources $APT_KEY_ROOT/sources.list.d/github-cli.sources.disabled"* ]]

  rm -f "$APT_KEY_ROOT/sources.list.d/github-cli.sources"
  printf 'deb https://cli.github.com/packages stable main\n' \
    > "$APT_KEY_ROOT/sources.list"
  run run_apt_keys_zsh 'update-apt --yes'

  [ "$status" -eq 1 ]
  [ ! -s "$APT_KEY_CURL_LOG" ]
  [ -z "$(install_calls)" ]
  [[ "$output" == *"It has no signed-by keyring, and ZDX renews only dedicated keyrings of GitHub CLI,"* ]]
  [[ "$output" == *"Or disable the source: comment out its entry in $APT_KEY_ROOT/sources.list"* ]]
}

@test "sys APT keys: a symlinked or group-writable keyring is never replaced" {
  printf 'fixture old-valid\n' > "$APT_KEY_ROOT/real-keyring.gpg"
  rm -f "$APT_KEY_KEYRING"
  ln -s "$APT_KEY_ROOT/real-keyring.gpg" "$APT_KEY_KEYRING"
  run run_apt_keys_zsh 'update-apt --yes'

  [ "$status" -eq 1 ]
  [ ! -s "$APT_KEY_CURL_LOG" ]
  [ -z "$(install_calls)" ]
  [ -L "$APT_KEY_KEYRING" ]
  [ "$(cat "$APT_KEY_ROOT/real-keyring.gpg")" = "fixture old-valid" ]
  [[ "$output" == *"ZDX does not replace its keyring because it is a symbolic link."* ]]

  rm -f "$APT_KEY_KEYRING"
  printf 'fixture old-valid\n' > "$APT_KEY_KEYRING"
  chmod -- 664 "$APT_KEY_KEYRING"
  run run_apt_keys_zsh 'update-apt --yes'

  [ "$status" -eq 1 ]
  [ ! -s "$APT_KEY_CURL_LOG" ]
  [ -z "$(install_calls)" ]
  [ "$(cat "$APT_KEY_KEYRING")" = "fixture old-valid" ]
  [[ "$output" == *"ZDX does not replace its keyring because it is group- or world-writable."* ]]
}

@test "sys APT keys: disabled renewal keeps the diagnosis and downloads nothing" {
  printf 'fixture old-expired\n' > "$APT_KEY_KEYRING"
  export SYS_APT_KEY_RENEWAL=0
  run run_apt_keys_zsh 'update-apt --yes'

  [ "$status" -eq 1 ]
  [ ! -s "$APT_KEY_CURL_LOG" ]
  [ ! -s "$APT_KEY_GPG_LOG" ]
  [ -z "$(install_calls)" ]
  [ "$(cat "$APT_KEY_LOG")" = $'simulate\nupdate' ]
  [[ "$output" == *"Key renewal:"*"off (SYS_APT_KEY_RENEWAL=0)"* ]]
  [[ "$output" == *"Automatic key renewal is off (SYS_APT_KEY_RENEWAL=0); it covers GitHub CLI,"* ]]
  [[ "$output" == *"APT index update failed."* ]]

  local value
  for value in maybe ''; do
    export SYS_APT_KEY_RENEWAL="$value"
    run run_apt_keys_zsh 'update-apt --yes'
    [ "$status" -eq 2 ]
    [[ "$output" == *"SYS_APT_KEY_RENEWAL must be exactly 0 or 1."* ]]
    # APT did not run again, not even for the simulation.
    [ "$(cat "$APT_KEY_LOG")" = $'simulate\nupdate' ]
  done
}

@test "sys APT keys: a dry run names the keys it would renew without downloading or installing" {
  printf 'fixture old-expired\n' > "$APT_KEY_KEYRING"
  run run_apt_keys_zsh 'update-apt --dry-run --yes'

  [ "$status" -eq 0 ]
  [[ "$output" == *"Key renewal:"*"known repositories; their publisher keys are installed with sudo"* ]]
  [[ "$output" == *"Renew key:"*"GitHub CLI (expired 2026-09-05): $APT_KEY_KEYRING"* ]]
  [[ "$output" == *"Key URL:"*"https://cli.github.com/packages/githubcli-archive-keyring.gpg"* ]]
  [[ "$output" == *"Dry run complete; APT state was not changed."* ]]
  [ ! -s "$APT_KEY_CURL_LOG" ]
  [ -z "$(install_calls)" ]
  [ "$(cat "$APT_KEY_LOG")" = "simulate" ]
  [ "$(cat "$APT_KEY_KEYRING")" = "fixture old-expired" ]
  # The dry run reads the local keyring only through gpg --show-keys.
  ! grep -Fq -- '--dearmor' "$APT_KEY_GPG_LOG" || false
  assert_no_key_workspace
}

@test "sys APT keys: the aggregate plan discloses key renewal in the APT scope" {
  printf 'fixture old-expired\n' > "$APT_KEY_KEYRING"
  run run_apt_keys_zsh '
    _sys_capabilities_refresh_for_command() { return 0; }
    _sys_step_applies() { [[ "$1" == "update-apt" ]]; }
    update-system --dry-run --yes
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"APT packages · sudo · key renewal for known repositories"* ]]
  [[ "$output" == *"Renew key:"*"GitHub CLI (expired 2026-09-05)"* ]]
  [[ "$output" == *"1 candidate, 1 signing key to renew"* ]]
  [ ! -s "$APT_KEY_CURL_LOG" ]
  [ -z "$(install_calls)" ]

  export SYS_APT_KEY_RENEWAL=0
  run run_apt_keys_zsh '
    _sys_capabilities_refresh_for_command() { return 0; }
    _sys_step_applies() { [[ "$1" == "update-apt" ]]; }
    update-system --dry-run --yes
  '
  [ "$status" -eq 0 ]
  [[ "$output" == *"APT packages · sudo"* ]]
  [[ "$output" != *"key renewal for known repositories"* ]]

  export SYS_APT_KEY_RENEWAL=2
  run run_apt_keys_zsh '
    _sys_capabilities_refresh_for_command() { return 0; }
    _sys_step_applies() { [[ "$1" == "update-apt" ]]; }
    update-system --dry-run --yes
  '
  [ "$status" -eq 2 ]
  [[ "$output" == *"SYS_APT_KEY_RENEWAL must be exactly 0 or 1."* ]]
}

@test "sys APT keys: an aggregate run reports the renewal in the step summary" {
  run run_apt_keys_zsh '
    _sys_capabilities_refresh_for_command() { return 0; }
    _sys_step_applies() { [[ "$1" == "update-apt" ]]; }
    _sys_update_lock_path() { REPLY="$HOME/.zdx-update-system.lock"; }
    _sys_update_preauthenticate() { REPLY=0; }
    update-system --yes
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"✔ Renewed the GitHub CLI signing key (7F38 BBB5 … 6231 3325)"* ]]
  [[ "$output" == *"[1/1] APT — updated: 1 upgraded, 0 newly installed, 0 removed, GitHub CLI key renewed"* ]]
  [[ "$output" == *"Update Summary"* ]]
}

@test "sys APT keys: the registry matches publisher hosts and paths exactly" {
  run run_apt_keys_zsh '
    local uri
    for uri in \
      https://cli.github.com/packages \
      https://CLI.GitHub.com/packages/ \
      https://cli.github.com/packagesX \
      http://cli.github.com/packages \
      https://user@cli.github.com/packages \
      https://cli.github.com:8443/packages \
      https://packages.cloud.google.com/apt \
      https://repo.charm.sh/apt/ \
      https://download.docker.com/linux/ubuntu \
      https://download.docker.com/linux/fedora \
      https://apt.releases.hashicorp.com \
      https://packages.microsoft.com/ubuntu/24.04/prod \
      https://deb.nodesource.com/node_22.x \
      https://dl.google.com/linux/chrome/deb \
      https://dl.google.com/other \
      https://ppa.launchpadcontent.net/git-core/ppa/ubuntu; do
      if _sys_apt_key_registry_match "$uri"; then
        print -r -- "$uri|${reply[1]}|${reply[2]}"
      else
        print -r -- "$uri|-"
      fi
    done
  '

  [ "$status" -eq 0 ]
  [ "$output" = "https://cli.github.com/packages|GitHub CLI|https://cli.github.com/packages/githubcli-archive-keyring.gpg
https://CLI.GitHub.com/packages/|GitHub CLI|https://cli.github.com/packages/githubcli-archive-keyring.gpg
https://cli.github.com/packagesX|-
http://cli.github.com/packages|-
https://user@cli.github.com/packages|-
https://cli.github.com:8443/packages|-
https://packages.cloud.google.com/apt|Google Cloud SDK|https://packages.cloud.google.com/apt/doc/apt-key.gpg
https://repo.charm.sh/apt/|Charm|https://repo.charm.sh/apt/gpg.key
https://download.docker.com/linux/ubuntu|Docker|https://download.docker.com/linux/ubuntu/gpg
https://download.docker.com/linux/fedora|-
https://apt.releases.hashicorp.com|HashiCorp|https://apt.releases.hashicorp.com/gpg
https://packages.microsoft.com/ubuntu/24.04/prod|Microsoft|https://packages.microsoft.com/keys/microsoft.asc
https://deb.nodesource.com/node_22.x|NodeSource|https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key
https://dl.google.com/linux/chrome/deb|Google Chrome|https://dl.google.com/linux/linux_signing_key.pub
https://dl.google.com/other|-
https://ppa.launchpadcontent.net/git-core/ppa/ubuntu|-" ]
}

@test "sys APT keys: APT 3 sqv reports of a missing key are classified as key problems" {
  run run_apt_keys_zsh '
    _sys_apt_classify_index_problem "Sub-process /usr/bin/sqv returned an error code (1), error message is: Missing key 7F38BBB59D064DBCB3D84D725612B36462313325, which is needed to verify signature."
    print -r -- "$REPLY"
  '

  [ "$status" -eq 0 ]
  [ "$output" = $'key\tsigning key not installed (Missing key 7F38BBB59D064DBCB3D84D725612B36462313325)' ]
}

@test "sys APT keys: a failure diagnosis keeps the caller's match arrays" {
  printf '%s\n' 'Err:6 https://user:secret@private.example/apt focal InRelease' \
    '  The following signatures were invalid: EXPKEYSIG 0123456789ABCDEF Example' \
    > "$APT_KEY_FAILURE_FILE"
  run run_apt_keys_zsh '
    match=(old) mbegin=(11) mend=(12)
    update-apt --yes
    print -r -- "apt=$? match=$match mbegin=$mbegin mend=$mend"
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"not with ZDX: https://private.example/apt focal needs key 0123456789ABCDEF."* ]]
  [[ "$output" == *"apt=1 match=old mbegin=11 mend=12" ]]
}

apt_inventory_interrupt_case() {
  export APT_REVIEW_MODE="$1" APT_REVIEW_STATUS="$2" APT_REVIEW_REAL_CAT
  APT_REVIEW_REAL_CAT=$(command -v cat)
  cat > "$TEST_MOCK_BIN/inventory-cat" <<'MOCK'
#!/usr/bin/env bash
if [[ "$*" == "-- $APT_KEY_SOURCE" ]]; then
  printf 'bounded-source-read -> %s\n' "$APT_REVIEW_STATUS" >> "$HOME/inventory-interruption.log"
  exit "$APT_REVIEW_STATUS"
fi
exec "$APT_REVIEW_REAL_CAT" "$@"
MOCK
  chmod -- 700 "$TEST_MOCK_BIN/inventory-cat"
  run run_apt_keys_zsh '
    functions[_review_original_tool_program]="${functions[_sys_tool_program]}"
    _sys_tool_program() {
      if [[ "$1" == cat ]]; then REPLY="$TEST_MOCK_BIN/inventory-cat"; return 0; fi
      _review_original_tool_program "$@"
    }
    if [[ "$APT_REVIEW_MODE" == dry ]]; then
      update-apt --dry-run --yes
    else
      update-apt --yes
    fi
  '
  [ -s "$HOME/inventory-interruption.log" ]
  if [ "$status" -ne "$APT_REVIEW_STATUS" ]; then
    printf 'actual-public-status=%s output=%s\n' "$status" "$output" >&2
    cat "$HOME/inventory-interruption.log" "$APT_KEY_LOG" >&2
    false
  fi
  [ ! -s "$APT_KEY_CURL_LOG" ]
  [ -z "$(install_calls)" ]
  [ "$(cat "$APT_KEY_LOG")" = simulate ]
  assert_no_key_workspace
}

@test "sys APT key scope: source interruption dry-run retains130" { apt_inventory_interrupt_case dry 130; }
@test "sys APT key scope: source interruption dry-run retains143" { apt_inventory_interrupt_case dry 143; }
@test "sys APT key scope: source interruption execution retains130 before index mutation" { apt_inventory_interrupt_case execute 130; }
@test "sys APT key scope: source interruption execution retains143 before index mutation" { apt_inventory_interrupt_case execute 143; }

apt_keyring_alias_consumer() {
  export APT_REVIEW_ALIAS
  if [ "$1" = traversal ]; then
    APT_REVIEW_ALIAS="$APT_KEY_ROOT/keyrings/../keyrings/githubcli-archive-keyring.gpg"
  else
    APT_REVIEW_ALIAS="$APT_KEY_ROOT/keyrings/foreign-alias.gpg"
    ln -s "$APT_KEY_KEYRING" "$APT_REVIEW_ALIAS"
  fi
  printf 'deb [signed-by=%s] https://apt.example.invalid stable main\n' "$APT_REVIEW_ALIAS"     > "$APT_KEY_ROOT/sources.list.d/foreign-alias.list"
  run run_apt_keys_zsh '
    [[ "$APT_REVIEW_ALIAS" -ef "$APT_KEY_KEYRING" ]] || exit 91
    print -u2 -r -- same-physical-keyring-proved
    update-apt --yes
  '
  if [ "$status" -ne 1 ]; then
    printf 'actual-public-status=%s output=%s\nkeyring-now=%s\n' "$status" "$output" "$(cat "$APT_KEY_KEYRING")" >&2
    install_calls >&2
    false
  fi
  [ ! -s "$APT_KEY_CURL_LOG" ]
  [ -z "$(install_calls)" ]
  [ "$(cat "$APT_KEY_KEYRING")" = 'fixture old-valid' ]
}
@test "sys APT key scope: a foreign dot-path consumer blocks renewal" { apt_keyring_alias_consumer traversal; }
@test "sys APT key scope: a foreign symlink consumer blocks renewal" { apt_keyring_alias_consumer symlink; }

@test "sys APT key scope: an unresolved consumer identity cannot authorize renewal" {
  printf 'deb [signed-by=%s] https://apt.example.invalid stable main\n' \
    "$APT_KEY_ROOT/keyrings/missing.gpg" > "$APT_KEY_ROOT/sources.list.d/other.list"
  apt_inventory_refuses_renewal
}

@test "sys APT key scope: a same-publisher physical alias still permits renewal" {
  ln -s "$APT_KEY_KEYRING" "$APT_KEY_ROOT/keyrings/publisher-alias.gpg"
  printf 'deb [signed-by=%s] https://cli.github.com/packages other main\n' \
    "$APT_KEY_ROOT/keyrings/publisher-alias.gpg" > "$APT_KEY_ROOT/sources.list.d/other.list"
  run run_apt_keys_zsh 'update-apt --yes'
  [ "$status" -eq 0 ] || { printf '%s\n' "$output" >&2; false; }
  [ "$(cat "$APT_KEY_KEYRING")" = $'binary\nold-expired new-ghcli' ]
  assert_no_key_workspace
}

apt_signed_by_lexical_consumer() {
  case "$1" in
    quoted-value) printf 'deb [signed-by="%s"] https://apt.example.invalid stable main\n' "$APT_KEY_KEYRING" ;;
    quoted-option) printf 'deb ["signed-by=%s"] https://apt.example.invalid stable main\n' "$APT_KEY_KEYRING" ;;
    encoded-root) printf 'deb [signed-by=%%2f%s] https://apt.example.invalid stable main\n' "${APT_KEY_KEYRING#/}" ;;
  esac > "$APT_KEY_ROOT/sources.list.d/foreign-lexical.list"
  run run_apt_keys_zsh 'update-apt --yes'
  if [ "$status" -ne 1 ]; then
    printf 'actual-public-status=%s output=%s\nkeyring-now=%s\n' "$status" "$output" "$(cat "$APT_KEY_KEYRING")" >&2
    install_calls >&2
    false
  fi
  [ ! -s "$APT_KEY_CURL_LOG" ]
  [ -z "$(install_calls)" ]
  [ "$(cat "$APT_KEY_KEYRING")" = 'fixture old-valid' ]
  assert_no_key_workspace
}
@test "sys APT key scope: quoted value cannot hide foreign consumer" { apt_signed_by_lexical_consumer quoted-value; }
@test "sys APT key scope: quoted assignment cannot hide foreign consumer" { apt_signed_by_lexical_consumer quoted-option; }
@test "sys APT key scope: encoded root cannot hide foreign consumer" { apt_signed_by_lexical_consumer encoded-root; }

@test "sys APT key scope: hash within option cannot hide foreign consumer" {
  export APT_REVIEW_ALIAS="$APT_KEY_ROOT/keyrings/foreign#alias.gpg"
  ln -s "$APT_KEY_KEYRING" "$APT_REVIEW_ALIAS"
  printf 'deb [signed-by=%s] https://apt.example.invalid stable main\n' "$APT_REVIEW_ALIAS" > "$APT_KEY_ROOT/sources.list.d/foreign-comment.list"
  run run_apt_keys_zsh '
    [[ "$APT_REVIEW_ALIAS" -ef "$APT_KEY_KEYRING" ]] || exit 91
    print -u2 -r -- same-physical-keyring-proved
    update-apt --yes
  '
  if [ "$status" -ne 1 ]; then
    printf 'actual-public-status=%s output=%s\nkeyring-now=%s\n' "$status" "$output" "$(cat "$APT_KEY_KEYRING")" >&2
    install_calls >&2
    false
  fi
  [ ! -s "$APT_KEY_CURL_LOG" ]
  [ -z "$(install_calls)" ]
  [ "$(cat "$APT_KEY_KEYRING")" = 'fixture old-valid' ]
  assert_no_key_workspace
}

@test "sys APT key scope: unknown Signed-By tokens make the inventory incomplete" {
  printf 'deb [signed-by=not-a-fingerprint] https://apt.example.invalid stable main\n' \
    > "$APT_KEY_ROOT/sources.list.d/other.list"
  apt_inventory_refuses_renewal
}

@test "sys APT key scope: a valid fingerprint-only consumer does not claim a file keyring" {
  printf 'deb [signed-by=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA!] https://apt.example.invalid stable main\n' \
    > "$APT_KEY_ROOT/sources.list.d/other.list"
  run run_apt_keys_zsh 'update-apt --yes'
  [ "$status" -eq 0 ] || { printf '%s\n' "$output" >&2; false; }
  [ "$(cat "$APT_KEY_KEYRING")" = $'binary\nold-expired new-ghcli' ]
  assert_no_key_workspace
}

apt_deb822_ascii_separator() {
  if [ "$1" = vt ]; then
    printf 'Types: deb\vdeb-src\n'
  elif [ "$1" = cr ]; then
    printf 'Types: deb\rdeb-src\n'
  else
    printf 'Types: deb\fdeb-src\n'
  fi > "$APT_KEY_ROOT/sources.list.d/foreign-control.sources"
  printf 'URIs: https://apt.example.invalid\nSuites: stable\nSigned-By: %s\n' "$APT_KEY_KEYRING" >> "$APT_KEY_ROOT/sources.list.d/foreign-control.sources"
  run run_apt_keys_zsh 'update-apt --yes'
  if [ "$status" -ne 1 ]; then
    printf 'actual-public-status=%s output=%s\nkeyring-now=%s\n' "$status" "$output" "$(cat "$APT_KEY_KEYRING")" >&2
    install_calls >&2
    false
  fi
  [ ! -s "$APT_KEY_CURL_LOG" ]
  [ -z "$(install_calls)" ]
  [ "$(cat "$APT_KEY_KEYRING")" = 'fixture old-valid' ]
  assert_no_key_workspace
}
@test "sys APT key scope: VT-separated Types cannot hide foreign consumer" { apt_deb822_ascii_separator vt; }
@test "sys APT key scope: FF-separated Types cannot hide foreign consumer" { apt_deb822_ascii_separator ff; }

@test "sys APT key scope: interior CR cannot hide foreign consumer" { apt_deb822_ascii_separator cr; }

@test "sys APT key scope: ordinary CRLF own-publisher source remains renewable" {
  rm -- "$APT_KEY_SOURCE"
  printf 'Types: deb\r\nURIs: https://cli.github.com/packages\r\nSuites: stable\r\nSigned-By: %s\r\n' "$APT_KEY_KEYRING" > "$APT_KEY_ROOT/sources.list.d/own-crlf.sources"
  run run_apt_keys_zsh 'update-apt --yes'
  [ "$status" -eq 0 ] || { printf '%s\n' "$output" >&2; false; }
  [ "$(cat "$APT_KEY_KEYRING")" = $'binary\nold-expired new-ghcli' ]
  [ "$(cat "$APT_KEY_CURL_LOG")" = "$(expected_curl_call)" ]
  assert_no_key_workspace
}

@test "sys APT key scope: padded field names cannot hide a foreign consumer" {
  printf 'Types : deb\nURIs: https://apt.example.invalid\nSuites: stable\nSigned-By: %s\n' "$APT_KEY_KEYRING" > "$APT_KEY_ROOT/sources.list.d/foreign-field-padding.sources"
  run run_apt_keys_zsh 'update-apt --yes'
  if [ "$status" -ne 1 ]; then
    printf 'actual-public-status=%s output=%s\nkeyring-now=%s\n' "$status" "$output" "$(cat "$APT_KEY_KEYRING")" >&2
    install_calls >&2
    false
  fi
  [ ! -s "$APT_KEY_CURL_LOG" ]
  [ -z "$(install_calls)" ]
  [ "$(cat "$APT_KEY_KEYRING")" = 'fixture old-valid' ]
  assert_no_key_workspace
}
