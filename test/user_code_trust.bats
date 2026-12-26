#!/usr/bin/env bats
# shellcheck disable=SC2016
#
# Ownership and permission checks before ZDX sources user code: the
# configuration, the overrides, and plugin entrypoints.

setup() {
  load test_helper
  TRUST_HOME="$TEST_TEMP_DIR/trust-home"
  mkdir -p "$TRUST_HOME/.config/zdx"
  chmod 755 "$TRUST_HOME" "$TRUST_HOME/.config" "$TRUST_HOME/.config/zdx"
  export TRUST_HOME
}

teardown() {
  cleanup_sandbox
}

# Starts ZDX with TRUST_HOME and prints the probe variable
# and whether the zdx router exists.
trust_start() {
  HOME="$TRUST_HOME" zsh -f -c '
    emulate -R zsh
    source "$1/functions.zsh"
    print -r -- "probe=${ZDX_TRUST_PROBE:-unset}"
    (( ${+functions[zdx]} )) && print -r -- "router=loaded"
  ' _ "$TEST_SUITE_ROOT"
}

@test "trusted user code: a private configuration loads" {
  printf '%s\n' 'typeset -g ZDX_TRUST_PROBE=config' > "$TRUST_HOME/.config/zdx/config.zsh"
  chmod 644 "$TRUST_HOME/.config/zdx/config.zsh"
  run trust_start
  [ "$status" -eq 0 ]
  [[ "$output" == *"probe=config"* ]]
  [[ "$output" != *"refusing to load"* ]]
  [[ "$output" == *"router=loaded"* ]]
}

@test "trusted user code: a configuration that a shared group can write is refused with the remedy" {
  use_test_accounts shared
  local config="$TRUST_HOME/.config/zdx/config.zsh"
  printf '%s\n' 'typeset -g ZDX_TRUST_PROBE=config' > "$config"
  chmod 664 "$config"
  run trust_start
  [ "$status" -eq 0 ]
  [[ "$output" == *"zdx: refusing to load user configuration $config"* ]]
  [[ "$output" == *"chmod -- go-w $config $TRUST_HOME/.config/zdx"* ]]
  [[ "$output" == *"probe=unset"* ]]
  [[ "$output" == *"router=loaded"* ]]
}

@test "trusted user code: files written under umask 002 load from a private group" {
  local name
  use_test_accounts private
  chmod 775 "$TRUST_HOME" "$TRUST_HOME/.config" "$TRUST_HOME/.config/zdx"
  for name in config overrides; do
    printf 'typeset -g ZDX_TRUST_PROBE="${ZDX_TRUST_PROBE-}+%s"\n' "$name" > "$TRUST_HOME/.config/zdx/$name.zsh"
    chmod 664 "$TRUST_HOME/.config/zdx/$name.zsh"
  done
  run -0 trust_start
  [ "$output" = $'probe=+config+overrides\nrouter=loaded' ]

  # Write access for everyone is never private.
  chmod 666 "$TRUST_HOME/.config/zdx/overrides.zsh"
  run -0 trust_start
  [[ "$output" == *"zdx: refusing to load user overrides"* ]]
  [[ "$output" == *"probe=+config"$'\n'* ]]
}

@test "trusted user code: group write access is private only while the group has no other member" {
  use_test_accounts private
  run -0 zsh -f -c '
    emulate -R zsh
    source "$1/functions.zsh" || exit 90
    accounts="$2"
    # Usage: check EXPECTED LABEL PASSWD GROUP UID GID MODE
    typeset -i cases=0
    check() {
      print -r -- "$3" >| "$accounts/passwd"
      print -r -- "$4" >| "$accounts/group"
      local -i rc=0
      _zdx_owner_only_write "$5" "$6" "$(( 8#$7 ))" || rc=$?
      (( rc == $1 )) || print -r -- "unexpected status $rc: $2"
      # The installer reads the same record sets below.
      (( ++cases ))
      command mkdir -p "$accounts/case-$cases" || return 1
      command cp -- "$accounts/passwd" "$accounts/group" "$accounts/case-$cases/" || return 1
      print -r -- "$1|$5|$6|$7|$2" > "$accounts/case-$cases/expected"
    }
    me=$EUID
    other=$(( EUID + 1 ))
    passwd=$'"'"'root:x:0:0:root:/root:/bin/sh\n'"'"'"me:x:$me:1000:Me,,,:/home/me:/bin/zsh"$'"'"'\n'"'"'"other:x:$other:4242::/home/other:/bin/sh"
    group=$'"'"'root:x:0:\nadm:x:4:syslog,me\nme:x:1000:\nmine:x:1500:me\nother:x:4242:\nteam:x:2000:me,other\nempty:x:3000:'"'"'
    check 0 "no write bits" "$passwd" "$group" $me 2000 755
    check 0 "own primary group" "$passwd" "$group" $me 1000 775
    check 0 "own supplementary group" "$passwd" "$group" $me 1500 664
    check 1 "own group and everyone" "$passwd" "$group" $me 1000 777
    check 1 "everyone but the group" "$passwd" "$group" $me 1000 757
    check 1 "group with a second member" "$passwd" "$group" $me 2000 775
    check 1 "group with a system account" "$passwd" "$group" $me 4 775
    check 1 "group of another account" "$passwd" "$group" $me 4242 775
    check 1 "group without members" "$passwd" "$group" $me 3000 775
    check 1 "group outside the files" "$passwd" "$group" $me 9999 775
    check 1 "group whose number is a prefix" "$passwd" "$group" $me 100 775
    check 1 "user outside the files" "${passwd/me:x:$me/me:x:77777}" "$group" $me 1000 775
    check 1 "second account with this primary group" "$passwd"$'"'"'\n'"'"'"guest:x:4300:1000::/x:/x" "$group" $me 1000 775
    check 1 "second entry for this group" "$passwd" "$group"$'"'"'\nalias:x:1000:other'"'"' $me 1000 775
    check 0 "second name of this user" "$passwd"$'"'"'\n'"'"'"alias:x:$me:1000::/x:/x" "${group/1500:me/1500:me,alias}" $me 1500 775
    check 1 "group record with a fifth field" "$passwd" "${group/1500:me/1500:me:other}" $me 1500 775
    check 1 "group record that hides a member" "$passwd" "${group/1500:me/1500:other:}" $me 1500 775
    check 1 "group record without a member field" "$passwd" "${group/:1000:/:1000}" $me 1000 775
    check 1 "group record without a name" "$passwd" "${group/me:x:1000/:x:1000}" $me 1000 775
    check 1 "short account with this primary group" "$passwd"$'"'"'\nextra:x:4300:1000'"'"' "$group" $me 1000 775
    check 1 "own account cut short" "me:x:$me:1000" "$group" $me 1000 775
    check 1 "account with an eighth field" "${passwd/zsh/zsh:}" "$group" $me 1000 775
    check 1 "account without a name" "$passwd"$'"'"'\n:x:4300:1000::/x:/x'"'"' "$group" $me 1000 775
    check 0 "short records of other groups" "$passwd"$'"'"'\nextra:x:4300:4242\n+\n'"'"' "$group"$'"'"'\nodd:x:4300\n+'"'"' $me 1000 775
    check 1 "object of root" "$passwd" "$group" 0 1000 775
    check 1 "object of another user" "$passwd" "$group" $other 4242 775
    _zdx_owner_only_write $me 1000 "0 + 1" && print -r -- "accepted an invalid mode"
    command rm -f -- "$accounts/passwd"
    _zdx_owner_only_write $me 1000 "$(( 8#775 ))" && print -r -- "accepted without account files"
    check 0 "account files again" "$passwd" "$group" $me 1000 775
    setopt force_float
    _zdx_owner_only_write $me 1000 509 || print -r -- "refused with FORCE_FLOAT"
    _zdx_owner_only_write $me 2000 509 && print -r -- "accepted a shared group with FORCE_FLOAT"
    :
  ' _ "$TEST_SUITE_ROOT" "$TEST_TEMP_DIR/accounts"
  [ -z "$output" ]

  run -0 _zdx_test_python - "$TEST_SUITE_ROOT/scripts/install_fs.py" "$TEST_TEMP_DIR/accounts" <<'PY'
import pathlib
import runpy
import shutil
import sys
import types

accounts = pathlib.Path(sys.argv[2])
allowed = runpy.run_path(sys.argv[1])['_zdx_install_owner_only_write']
cases = sorted(accounts.glob('case-*'))
assert len(cases) > 20, len(cases)
for case in cases:
    status, uid, gid, mode, label = (case / 'expected').read_text().rstrip('\n').split('|')
    for name in ('passwd', 'group'):
        shutil.copy(case / name, accounts / name)
    result = allowed(types.SimpleNamespace(st_mode=int(mode, 8), st_uid=int(uid), st_gid=int(gid)))
    if result != (status == '0'):
        print('the installer disagrees: ' + label)
PY
  [ -z "$output" ]
}

@test "trusted user code: macOS accepts the group of Homebrew's directories and no other" {
  run -0 zsh -f -c '
    emulate -R zsh
    source "$1/functions.zsh" || exit 90
    OSTYPE=darwin24.0
    for gid in 80 20 1000; do
      _zdx_owner_only_write $EUID $gid "$(( 8#775 ))"
      print -rn -- "$gid=$? "
    done
    _zdx_owner_only_write 0 80 "$(( 8#775 ))"
    print -r -- "root=$?"
  ' _ "$TEST_SUITE_ROOT"
  [ "$output" = "80=0 20=1 1000=1 root=1" ]
}

@test "trusted user code: overrides follow the same rule" {
  local overrides="$TRUST_HOME/.config/zdx/overrides.zsh"
  printf '%s\n' 'typeset -g ZDX_TRUST_PROBE=overrides' > "$overrides"
  chmod 600 "$overrides"
  run -0 trust_start
  [[ "$output" == *"probe=overrides"* ]]

  chmod 606 "$overrides"
  run -0 trust_start
  [[ "$output" == *"zdx: refusing to load user overrides $overrides"* ]]
  [[ "$output" == *"probe=unset"* ]]
}

@test "trusted user code: hard links and writable directories are refused" {
  use_test_accounts shared
  local config="$TRUST_HOME/.config/zdx/config.zsh"
  printf '%s\n' 'typeset -g ZDX_TRUST_PROBE=config' > "$config"
  chmod 644 "$config"
  ln "$config" "$TEST_TEMP_DIR/second-link"
  run -0 trust_start
  [[ "$output" == *"probe=unset"* ]]
  [[ "$output" == *"zdx: refusing to load user configuration $config"* ]]

  rm "$TEST_TEMP_DIR/second-link"
  chmod 775 "$TRUST_HOME/.config/zdx"
  run -0 trust_start
  [[ "$output" == *"probe=unset"* ]]
  [[ "$output" == *"zdx: refusing to load user configuration $config"* ]]
}

@test "trusted user code: dotfile links are followed and checked hop by hop" {
  use_test_accounts shared
  local config="$TRUST_HOME/.config/zdx/config.zsh"
  mkdir -p "$TRUST_HOME/dotfiles/zdx"
  chmod 755 "$TRUST_HOME/dotfiles" "$TRUST_HOME/dotfiles/zdx"
  printf '%s\n' 'typeset -g ZDX_TRUST_PROBE=linked' > "$TRUST_HOME/dotfiles/zdx/config.zsh"
  chmod 644 "$TRUST_HOME/dotfiles/zdx/config.zsh"
  ln -s ../../dotfiles/zdx/config.zsh "$config"
  run -0 trust_start
  [[ "$output" == *"probe=linked"* ]]

  # A second hop through a directory that other users can write.
  mkdir -p "$TEST_TEMP_DIR/shared"
  chmod 777 "$TEST_TEMP_DIR/shared"
  ln -s "$TRUST_HOME/dotfiles/zdx/config.zsh" "$TEST_TEMP_DIR/shared/hop"
  rm "$config"
  ln -s "$TEST_TEMP_DIR/shared/hop" "$config"
  run -0 trust_start
  [[ "$output" == *"probe=unset"* ]]
  [[ "$output" == *"zdx: refusing to load user configuration $config"* ]]

  # A target inside a group-writable directory.
  rm "$config"
  chmod 775 "$TRUST_HOME/dotfiles/zdx"
  ln -s ../../dotfiles/zdx/config.zsh "$config"
  run -0 trust_start
  [[ "$output" == *"probe=unset"* ]]
}

@test "trusted user code: read-only root-owned Nix store files are accepted" {
  run zsh -f -c '
    emulate -R zsh
    source "$1/functions.zsh" 2>/dev/null || exit 90
    typeset -gA fake_state=(
      /nix "0 $(( 8#040755 ))"
      /nix/store "0 $(( 8#041775 ))"
      /nix/store/abc-home-manager-files "0 $(( 8#040555 ))"
      /nix/store/abc-home-manager-files/zdx "0 $(( 8#040555 ))"
    )
    zstat() {
      local target="${@[-1]}" name="" previous=""
      for name in "$@"; do
        [[ "$previous" == -LH ]] && break
        previous="$name"
      done
      (( ${+fake_state[$target]} )) || return 1
      local -a fields=(${=fake_state[$target]})
      set -A "$name" uid "${fields[1]}" mode "${fields[2]}"
    }
    file=/nix/store/abc-home-manager-files/zdx/config.zsh
    _zdx_nix_store_file_trusted "$file" 0 $(( 8#100444 )) && print store-file
    _zdx_nix_store_file_trusted "$file" 0 $(( 8#100644 )) || print writable-refused
    _zdx_nix_store_file_trusted "$file" 1000 $(( 8#100444 )) || print user-refused
    fake_state[/nix/store]="0 $(( 8#040777 ))"
    _zdx_nix_store_file_trusted "$file" 0 $(( 8#100444 )) || print open-store-refused
    _zdx_nix_store_file_trusted /etc/zdx/config.zsh 0 $(( 8#100444 )) || print outside-refused
  ' _ "$TEST_SUITE_ROOT"
  [ "$status" -eq 0 ]
  [ "$output" = $'store-file\nwritable-refused\nuser-refused\nopen-store-refused\noutside-refused' ]
}

@test "trusted user code: overrides keep winning after a lazy suite load" {
  printf '%s\n' 'sys-info() { print -r -- "override:sys-info"; }' \
    > "$TRUST_HOME/.config/zdx/overrides.zsh"
  chmod 600 "$TRUST_HOME/.config/zdx/overrides.zsh"
  run env -u TEST_TEMP_DIR -u BATS_TEST_DIRNAME HOME="$TRUST_HOME" \
    ZDX_LAZY_LOAD=1 zsh -f -c '
      emulate -R zsh
      source "$1/functions.zsh" || exit 90
      sys-info
      sys-health --help >/dev/null 2>&1
      (( ${+functions[_sys_dispatch]} )) && print -r -- "suite=loaded"
      sys-info
    ' _ "$TEST_SUITE_ROOT"
  [ "$status" -eq 0 ]
  [ "$output" = $'override:sys-info\nsuite=loaded\noverride:sys-info' ]

  run env HOME="$TRUST_HOME" zsh -f -c '
    emulate -R zsh
    source "$1/functions.zsh" || exit 90
    sys-info
  ' _ "$TEST_SUITE_ROOT"
  [ "$status" -eq 0 ]
  [ "$output" = "override:sys-info" ]
}

@test "trusted user code: an override can call the command it replaces in both loading modes" {
  cat > "$TRUST_HOME/.config/zdx/overrides.zsh" <<'ZSH'
functions[_original_info]=$functions[sys-info]
sys-info() { print -r -- "before:$#"; _original_info "$@"; }
functions[_original_health]=$functions[sys-health]
ZSH
  chmod -- 600 "$TRUST_HOME/.config/zdx/overrides.zsh"
  local mode
  for mode in 0 1; do
    run env -u TEST_TEMP_DIR -u BATS_TEST_DIRNAME HOME="$TRUST_HOME" \
      ZDX_EAGER_LOAD="$mode" zsh -f -c '
        emulate -R zsh
        source "$1/functions.zsh" || exit 90
        # The first call loads the suite through the copy.
        local copy=""
        for copy in sys-info sys-info _original_info _original_health; do
          "$copy" --help 2> "$HOME/usage"
          print -r -- "$copy=$? ${${(f)$(<"$HOME/usage")}[1]%% \[*}"
        done
      ' _ "$TEST_SUITE_ROOT"
    [ "$status" -eq 0 ]
    [ "$output" = $'before:1\nsys-info=0 Usage: sys-info\nbefore:1\nsys-info=0 Usage: sys-info\n_original_info=0 Usage: sys-info\n_original_health=0 Usage: sys-health' ]
  done
}

@test "trusted user code: a command that overrides.zsh copies onto another works in both loading modes" {
  cat > "$TRUST_HOME/.config/zdx/overrides.zsh" <<'ZSH'
functions -c sys-health sys-info
# Two commands trade places.
functions -c sys-ports _user_swap
functions -c sys-services sys-ports
functions -c _user_swap sys-services
ZSH
  chmod -- 600 "$TRUST_HOME/.config/zdx/overrides.zsh"
  local mode first
  for mode in 0 1; do
    for first in sys-info sys-ports sys-services _user_swap sys-health; do
      run env -u TEST_TEMP_DIR -u BATS_TEST_DIRNAME HOME="$TRUST_HOME" \
        ZDX_EAGER_LOAD="$mode" zsh -f -c '
          emulate -R zsh
          source "$1/functions.zsh" || exit 90
          local copy=""
          for copy in "$2" sys-info sys-ports sys-services _user_swap sys-health; do
            "$copy" --help 2> "$HOME/usage"
            print -r -- "$copy=$? $(command grep -om1 "sys-[a-z]*" "$HOME/usage")"
          done
        ' _ "$TEST_SUITE_ROOT" "$first"
      [ "$status" -eq 0 ]
      [ "${output#*$'\n'}" = $'sys-info=0 sys-health\nsys-ports=0 sys-services\nsys-services=0 sys-ports\n_user_swap=0 sys-ports\nsys-health=0 sys-health' ] || {
        printf 'eager=%s, first %s: %s\n' "$mode" "$first" "$output" >&2
        false
      }
    done
  done
}

@test "trusted user code: overrides load under the array and expansion options of the startup files" {
  printf '%s\n' 'sys-info() { print -r -- "override:$1"; }' \
    > "$TRUST_HOME/.config/zdx/overrides.zsh"
  chmod -- 600 "$TRUST_HOME/.config/zdx/overrides.zsh"
  local mode option
  for mode in 0 1; do
    for option in ksh_arrays sh_word_split no_unset glob_subst; do
      run env -u TEST_TEMP_DIR -u BATS_TEST_DIRNAME HOME="$TRUST_HOME" \
        ZDX_EAGER_LOAD="$mode" zsh -f -c '
          emulate -R zsh
          setopt "$2"
          source "$1/functions.zsh" || exit 90
          [[ -o "$2" ]] || exit 91
          sys-info argument
        ' _ "$TEST_SUITE_ROOT" "$option"
      [ "$status" -eq 0 ] || { printf '%s %s: %s\n' "$mode" "$option" "$output" >&2; false; }
      [ "$output" = "override:argument" ]
    done
  done
}

@test "trusted user code: a lazy load keeps the meaning of an override" {
  cat > "$TRUST_HOME/.config/zdx/overrides.zsh" <<'ZSH'
sys-info() { print -r -- 'it''s mine'; }
_user_helper() { print -r -- helper; }
emulate zsh -c 'sys-ports() { print -r -- ports; }'
autoload -Uz _user_missing
ZSH
  chmod -- 600 "$TRUST_HOME/.config/zdx/overrides.zsh"
  printf '%s\n' "_user_earlier() { print -r -- 'a''b'; }" > "$TRUST_HOME/earlier.zsh"
  run env -u TEST_TEMP_DIR -u BATS_TEST_DIRNAME HOME="$TRUST_HOME" \
    ZDX_LAZY_LOAD=1 zsh -f -c '
      emulate -R zsh
      setopt rc_quotes
      # A function from an earlier startup file is not an override.
      source "$HOME/earlier.zsh"
      # Startup reports nothing, not even for the missing autoload file.
      source "$1/functions.zsh" || exit 90
      (( ! ${+_ZDX_OVERRIDE_FUNCTIONS[_user_earlier]} )) || exit 91
      unsetopt rc_quotes
      alias print="print aliased"
      sys-info
      sys-health --help 2> "$HOME/load.err" || exit 92
      (( ${+functions[_sys_dispatch]} )) || exit 93
      sys-info
      sys-ports
      _user_helper
      _user_earlier
      [[ "$(<"$HOME/load.err")" == "Usage: sys-health"* ]]
    ' _ "$TEST_SUITE_ROOT"
  [ "$status" -eq 0 ]
  [ "$output" = $'it\'s mine\nit\'s mine\nports\nhelper\na\'b' ]
}

@test "trusted user code: failed overrides are recorded and startup continues after warning" {
  printf '%s\n' \
    'sys-info() { print -r -- "override:sys-info"; }' \
    '_user_override_probe() { print -r -- "override:helper"; }' \
    'setopt glob_dots' \
    'false' > "$TRUST_HOME/.config/zdx/overrides.zsh"
  chmod -- 600 "$TRUST_HOME/.config/zdx/overrides.zsh"
  run env HOME="$TRUST_HOME" zsh -f -c '
    emulate -R zsh
    cd "$HOME" || exit 90
    unset TEST_TEMP_DIR BATS_TEST_DIRNAME
    source "$1/functions.zsh" > "$HOME/source.out" 2> "$HOME/source.err"
    rc=$?
    print -r -- "source=$rc loaded=${_ZDX_FUNCTIONS_SOURCED-absent}"
    [[ "$rc" == 0 && ! -s "$HOME/source.out" ]] || exit 91
    [[ "$(<"$HOME/source.err")" == *"failed to load user overrides"* ]] || exit 92
    [[ -o glob_dots ]] || exit 93
    sys-info || exit 94
    sys-health --help > /dev/null 2>&1 || exit 95
    sys-info || exit 96
    _user_override_probe || exit 97
    [[ -o glob_dots ]] || exit 98
  ' _ "$TEST_SUITE_ROOT"
  [ "$status" -eq 0 ]
  [ "$output" = $'source=0 loaded=1\noverride:sys-info\noverride:sys-info\noverride:helper' ]
}

@test "trusted user code: failed overrides do not prevent wrapper completion registration" {
  printf '%s\n' 'return 7' > "$TRUST_HOME/.config/zdx/overrides.zsh"
  chmod -- 600 "$TRUST_HOME/.config/zdx/overrides.zsh"
  run env HOME="$TRUST_HOME" zsh -f -c '
    emulate -R zsh
    cd "$HOME" || exit 90
    unset TEST_TEMP_DIR BATS_TEST_DIRNAME
    compdef() { print -r -- "$*" >> "$HOME/completions.called"; }
    source "$1/zdx-suite.plugin.zsh" > "$HOME/source.out" 2> "$HOME/source.err"
    rc=$?
    print -r -- "source=$rc wrapper=${_ZDX_PLUGIN_SOURCED-absent}"
    [[ "$rc" == 0 && ! -s "$HOME/source.out" ]] || exit 91
    [[ "$(<"$HOME/source.err")" == *"failed to load user overrides"* ]] || exit 92
    [[ "$(<"$HOME/completions.called")" == *"_zdx-menu zdx zdx-menu"* ]] || exit 93
  ' _ "$TEST_SUITE_ROOT"
  [ "$status" -eq 0 ]
  [ "$output" = 'source=0 wrapper=1' ]
}

@test "trusted user code: a successful overrides file produces no failure warning" {
  printf '%s\n' 'sys-info() { print -r -- "override:sys-info"; }' \
    ':' > "$TRUST_HOME/.config/zdx/overrides.zsh"
  chmod -- 600 "$TRUST_HOME/.config/zdx/overrides.zsh"
  run env HOME="$TRUST_HOME" zsh -f -c '
    emulate -R zsh
    cd "$HOME" || exit 90
    unset TEST_TEMP_DIR BATS_TEST_DIRNAME
    source "$1/functions.zsh" > "$HOME/source.out" 2> "$HOME/source.err" || exit 91
    [[ ! -s "$HOME/source.out" && ! -s "$HOME/source.err" ]] || exit 92
    sys-health --help > /dev/null 2>&1 || exit 93
    sys-info
  ' _ "$TEST_SUITE_ROOT"
  [ "$status" -eq 0 ]
  [ "$output" = 'override:sys-info' ]
}

@test "trusted user code: a failed configuration still returns its status without a loaded sentinel" {
  printf '%s\n' 'return 7' > "$TRUST_HOME/.config/zdx/config.zsh"
  chmod -- 600 "$TRUST_HOME/.config/zdx/config.zsh"
  run env HOME="$TRUST_HOME" zsh -f -c '
    emulate -R zsh
    cd "$HOME" || exit 90
    unset TEST_TEMP_DIR BATS_TEST_DIRNAME
    source "$1/functions.zsh" > "$HOME/source.out" 2> "$HOME/source.err"
    rc=$?
    print -r -- "source=$rc loaded=${_ZDX_FUNCTIONS_SOURCED-absent}"
    [[ "$rc" == 7 && ! -s "$HOME/source.out" ]] || exit 91
    [[ ! -n "${_ZDX_FUNCTIONS_SOURCED-}" ]] || exit 92
    [[ "$(<"$HOME/source.err")" == *"failed to load user configuration"* ]] || exit 93
  ' _ "$TEST_SUITE_ROOT"
  [ "$status" -eq 0 ]
  [ "$output" = 'source=7 loaded=absent' ]
}
