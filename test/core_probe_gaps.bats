#!/usr/bin/env bats
# shellcheck disable=SC2016
#
# Failed reads in the confirmation prompt: the core prompt and the copy that
# each shipped suite generates from it. Returned statuses are deterministic
# injections through a controlled read, not signals delivered by a terminal.

setup() {
  load test_helper
}

teardown() { cleanup_sandbox; }

@test "confirmation prompts: line and key reads in the core prompt and every generated copy keep returned interruptions and map other failures to unavailable" {
  run zsh -f -c '
    emulate -R zsh
    source "$1/functions.zsh" || exit 90
    local suite=""
    for suite in sys dev; do
      source "$1/functions/$suite-common.zsh" || exit 91
    done
    _confirm_read_error() { print -u2 -r -- "error: $1"; }
    _confirm_read_available() { return 0; }
    # A controlled read boundary exercises each unchanged real prompt body.
    # eof delegates to the actual builtin against /dev/null; 7 is an
    # ordinary non-interruption failure. No terminal or signal is required.
    read() {
      print -r -- "$CONFIRM_READ_HELPER|$CONFIRM_READ_STYLE|$CONFIRM_READ_CODE|${(j: :)@}" \
        >> "$HOME/gap-read.calls"
      [[ "$CONFIRM_READ_CODE" == eof ]] && { builtin read "$@"; return $?; }
      return "$CONFIRM_READ_CODE"
    }
    local CONFIRM_READ_HELPER="" CONFIRM_READ_STYLE="" CONFIRM_READ_CODE=""
    local -a helpers=(
      _zdx_confirm_prompt _sys_confirm_prompt _dev_confirm_prompt
    )
    local -i rc=0 expected=0 checked=0
    local -a receipts=()
    local expected_read=""
    for CONFIRM_READ_HELPER in "${helpers[@]}"; do
      (( ${+functions[$CONFIRM_READ_HELPER]} )) || exit 31
      for CONFIRM_READ_STYLE in line key; do
        expected_read="-r zcp_reply"
        [[ "$CONFIRM_READ_STYLE" == key ]] && expected_read="-r -k 1 -u 0 zcp_reply"
        for CONFIRM_READ_CODE in 130 143 eof 7; do
          expected=2
          [[ "$CONFIRM_READ_CODE" == (130|143) ]] && expected=$CONFIRM_READ_CODE
          rc=0
          "$CONFIRM_READ_HELPER" --style "$CONFIRM_READ_STYLE" \
            --error _confirm_read_error --available _confirm_read_available -- "Proceed?" \
            </dev/null >"$HOME/gap-prompt.stdout" 2>"$HOME/gap-prompt.stderr" || rc=$?
          (( rc == expected )) || exit 32
          [[ ! -s "$HOME/gap-prompt.stdout" ]] || exit 33
          (( ++checked ))
          receipts=("${(@f)$(<"$HOME/gap-read.calls")}")
          (( ${#receipts} == checked )) || exit 34
          [[ "${receipts[-1]}" == "$CONFIRM_READ_HELPER|$CONFIRM_READ_STYLE|$CONFIRM_READ_CODE|$expected_read" ]] || exit 35
        done
      done
    done
    # 3 prompts x 2 styles x 4 read outcomes.
    (( checked == 24 )) || exit 36
    unfunction read
    print -r -- read-status-table
  ' _ "$TEST_SUITE_ROOT" </dev/null
  [ "$status" -eq 0 ]
  [ "$output" = read-status-table ]
}
