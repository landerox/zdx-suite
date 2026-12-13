#!/usr/bin/env bats
# shellcheck disable=SC2016
#
# zdx --version when the Command Line Tools check of its Git candidate times
# out or is interrupted. Each case loads the real core and rewrites only the
# Apple path spelling in the classifier, so a private mock stands where the
# placeholder would be. No host Apple executable runs.

setup() {
  load test_helper
  load core_probe_test_helper
  load core_clt_consumer_test_helper
  make_core_probe_path
  clt_consumer_setup
}

teardown() { cleanup_sandbox; }

@test "CLT consumers: version omits optional checkout metadata after a secondary timeout without running Git" {
  export CLT_CONSUMER_XCODE_RC=124
  run run_clt_consumer_zsh '
    zdx --version >"$HOME/version.stdout" 2>"$HOME/version.stderr" || exit 31
    [[ "$(<"$HOME/version.stdout")" == "ZDX (Zsh Developer Experience) v${_ZDX_RELEASE_VERSION}" ]] || exit 32
    [[ ! -e "$HOME/candidate-git.calls" && -s "$HOME/clt.argv" ]] || exit 33
    print -r -- release-only
  '
  [ "$status" -eq 0 ]
  [ "$output" = release-only ]
}

@test "CLT consumers: version propagates secondary interruption without printing a successful version" {
  local code
  for code in 130 143; do
    export CLT_CONSUMER_XCODE_RC="$code"
    run run_clt_consumer_zsh '
      local -i rc=0
      zdx --version >"$HOME/version.stdout" 2>"$HOME/version.stderr" || rc=$?
      (( rc == CLT_CONSUMER_XCODE_RC )) || exit 31
      [[ ! -s "$HOME/version.stdout" && -s "$HOME/clt.argv" ]] || exit 32
      [[ ! -e "$HOME/candidate-git.calls" ]] || exit 33
      print -r -- interrupted
    '
    [ "$status" -eq 0 ]
    [ "$output" = interrupted ]
  done
}
