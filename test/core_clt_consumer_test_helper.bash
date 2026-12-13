# Fixtures for the public consumer of the Command Line Tools classifier.
# Load after test_helper and core_probe_test_helper, and call
# make_core_probe_path before clt_consumer_setup.

clt_consumer_setup() {
  # zdx --version inspects the checkout that owns _ZDX_FUNCTIONS_DIR. This
  # root looks like a Git work tree, so the probe reaches the candidate check.
  mkdir -p "$HOME/release/functions" "$HOME/release/.git" || return 1
  # The secondary check ends with the status that the test injects through
  # CLT_CONSUMER_XCODE_RC. It records every call and reports any input that
  # it could read.
  core_probe_program xcode-select <<'MOCK'
[[ "$#" -eq 1 && "$1" == -p ]] || exit 97
printf '%s\0' "$0" "$@" >> "$HOME/clt.argv"
if IFS= read -r unexpected; then
  : > "$HOME/clt-stdin-consumed"
  exit 98
fi
exit "${CLT_CONSUMER_XCODE_RC:?the test must inject a status}"
MOCK
  # The candidate that stands where Apple's placeholder would be. An uncertain
  # check must never start it, so every call is recorded and refused.
  core_probe_program git <<'MOCK'
printf '%s\n' "$*" >> "$HOME/candidate-git.calls"
exit 97
MOCK
  printf '%s\n' 'Readable CLT input must remain with its caller.' >"$HOME/clt.stdin"
}

# Runs PROGRAM in a shell that loaded the real core and then treats the
# private mock directory as the place where Apple's placeholders live. After
# PROGRAM it checks what the consumer owes its caller: standard input is still
# unread, the xcode-select shell function was never used, and every check went
# through the timeout service with a bound and the resolved absolute path.
run_clt_consumer_zsh() {
  local program="$1"
  # A BATS case may launch several independent shells. Reset only this
  # fixture's explicit observation files between them, never its mock tools.
  rm -f -- "$HOME/clt.argv" "$HOME/candidate-git.calls" \
    "$HOME/clt-timeout.argv" "$HOME/xcode-function-ran" \
    "$HOME/clt-stdin-consumed" || return 1
  zsh -f -c '
    emulate -R zsh
    source "$1/functions.zsh" || exit 90
    cd "$HOME" || exit 91
    # Rewrite only the Apple path spelling in the real classifier. The rest of
    # its body stays as shipped; a classifier without that spelling stops here.
    () {
      emulate -L zsh
      unsetopt aliases
      local apple="/usr/bin/\$cmd" private="\${CORE_PROBE_BIN}/\$cmd"
      local body="${functions[_zdx_probe_clt_placeholder]-}"
      [[ "$body" == *"$apple"* ]] || return 1
      functions[_zdx_probe_clt_placeholder]=${body//"$apple"/$private}
    } || exit 99
    path=("$CORE_PROBE_BIN")
    rehash
    # The candidate and the env that would start it must both be runnable.
    # Otherwise "Git never ran" would also hold for a consumer that tried.
    [[ -x "$CORE_PROBE_BIN/env" && -x "$CORE_PROBE_BIN/git" ]] || exit 93
    OSTYPE=darwin23
    _ZDX_FUNCTIONS_DIR="$HOME/release/functions"
    # Trace only the real timeout service and delegate its unchanged body.
    functions[_clt_consumer_real_timeout]="${functions[_zdx_run_with_timeout]}"
    _zdx_run_with_timeout() {
      if [[ "${2:t}" == xcode-select ]]; then
        printf "%s\0" "$@" >> "$HOME/clt-timeout.argv"
      fi
      _clt_consumer_real_timeout "$@"
    }
    xcode-select() { print -r -- shadow > "$HOME/xcode-function-ran"; return 97; }
    exec < "$HOME/clt.stdin" || exit 94
    '"$program"'
    local fixture_unread=""
    IFS= read -r fixture_unread || exit 95
    [[ "$fixture_unread" == "Readable CLT input must remain with its caller." \
      && ! -e "$HOME/xcode-function-ran" && ! -e "$HOME/clt-stdin-consumed" ]] || exit 96
    local fixture_raw="$(<"$HOME/clt-timeout.argv")" fixture_nul="${(#):-0}"
    [[ -n "$fixture_raw" && "$fixture_raw" == *"$fixture_nul" \
      && "$fixture_raw" != "$fixture_nul"* \
      && "$fixture_raw" != *"$fixture_nul$fixture_nul"* ]] || exit 97
    fixture_raw="${fixture_raw%"$fixture_nul"}"
    local -a fixture_trace=("${(@0)fixture_raw}")
    local -i fixture_index=1
    (( ${#fixture_trace} > 0 && ${#fixture_trace} % 3 == 0 )) || exit 97
    for (( fixture_index=1; fixture_index <= ${#fixture_trace}; fixture_index+=3 )); do
      [[ "${fixture_trace[$fixture_index]}" == <1-600> \
        && "${fixture_trace[$((fixture_index+1))]}" == "$CORE_PROBE_BIN/xcode-select" \
        && "${fixture_trace[$((fixture_index+2))]}" == -p ]] || exit 98
    done
  ' _ "$TEST_SUITE_ROOT" </dev/null
}
