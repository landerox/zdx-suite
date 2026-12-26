#!/usr/bin/env bats
# shellcheck disable=SC2016
#
# A command menu begins with a section row, which is not an action. Menus add
# a binding that starts the cursor on the first action when the installed fzf
# supports the load event and the pos action, and only then. With the same
# binding, a selected section row reopens the menu on the first action below
# it instead of closing the menu.

setup() {
  load test_helper
  export ZDX_FZF_START_ROW=auto
  export START_ROW_ARGS="$TEST_TEMP_DIR/fzf-args"
  export START_ROW_PROBES="$TEST_TEMP_DIR/fzf-probes"
  export START_ROW_CALLS="$TEST_TEMP_DIR/fzf-calls"
  export START_ROW_INPUT="$TEST_TEMP_DIR/fzf-input"
  mkdir -p "$HOME/project"
  cat > "$TEST_MOCK_BIN/fzf" <<'MOCK'
#!/usr/bin/env bash
for arg in "$@"; do
  if [[ "$arg" == --filter=probe ]]; then
    printf '%s\n' "$*" >> "$START_ROW_PROBES"
    if [[ "${MOCK_FZF_START_ROW:-1}" == 1 ]]; then
      cat
      exit 0
    fi
    printf 'unsupported key: load\n' >&2
    exit 2
  fi
done
call=0
[[ -f "$START_ROW_CALLS" ]] && call=$(<"$START_ROW_CALLS")
call=$((call + 1))
printf '%s\n' "$call" > "$START_ROW_CALLS"
printf '%s\n' "$@" > "$START_ROW_ARGS"
printf '%s\n' "$@" > "$START_ROW_ARGS.$call"
cat > "$START_ROW_INPUT.$call"
# The first picker selects the row that MOCK_FZF_SELECT names; later ones cancel.
if [[ -n "${MOCK_FZF_SELECT:-}" && "$call" -eq 1 ]]; then
  grep -F -m1 -- "$MOCK_FZF_SELECT" "$START_ROW_INPUT.$call" || exit 1
  exit 0
fi
exit 130
MOCK
  chmod +x "$TEST_MOCK_BIN/fzf"
}

teardown() {
  cleanup_sandbox
}

@test "menu start row: the option names the first row that is not a section" {
  run run_zsh '
    local REPLY=""
    _zdx_fzf_start_row_option "── One ──|:|First." "── Two ──|:|Second." \
      "  Run Task|task|Runs it." "  Run Other|other|Runs it." || exit 2
    [[ "$REPLY" == "--bind=load:pos(3),change:first" ]] || exit 3

    # A menu that already begins with an action needs no binding or probe.
    REPLY=stale
    _zdx_fzf_start_row_option "  Run Task|task|Runs it." "── One ──|:|First." \
      && exit 4
    [[ -z "$REPLY" ]] || exit 5
    REPLY=stale
    _zdx_fzf_start_row_option "── One ──|:|First." && exit 6
    _zdx_fzf_start_row_option && exit 7
    [[ -z "$REPLY" ]] || exit 8
  '
  [ "$status" -eq 0 ]
  # One probe per fzf executable for the whole shell session.
  [ "$(wc -l < "$START_ROW_PROBES")" -eq 1 ]
  grep -Fq -- '--bind=load:pos(1),change:first' "$START_ROW_PROBES"
}

@test "menu start row: fzf without the binding keeps the first row" {
  export MOCK_FZF_START_ROW=0
  run run_zsh '
    local REPLY=stale
    _zdx_fzf_start_row_option "── One ──|:|First." "  Run Task|task|Runs it." \
      && exit 2
    [[ -z "$REPLY" ]] || exit 3
    _zdx_fzf_start_row_option "── One ──|:|First." "  Run Task|task|Runs it." \
      && exit 4
    exit 0
  '
  [ "$status" -eq 0 ]
  [ "$(wc -l < "$START_ROW_PROBES")" -eq 1 ]
}

@test "menu start row: ZDX_FZF_START_ROW forces or disables the binding without a probe" {
  run run_zsh '
    local REPLY=""
    local -a rows=("── One ──|:|First." "  Run Task|task|Runs it.")
    ZDX_FZF_START_ROW=1 _zdx_fzf_start_row_option "${rows[@]}" || exit 2
    [[ "$REPLY" == "--bind=load:pos(2),change:first" ]] || exit 3
    ZDX_FZF_START_ROW=0 _zdx_fzf_start_row_option "${rows[@]}" && exit 4
    [[ -z "$REPLY" ]] || exit 5
    ZDX_FZF_START_ROW=yes _zdx_fzf_start_row_option "${rows[@]}" && exit 6
    [[ -z "$REPLY" ]] || exit 7
  '
  [ "$status" -eq 0 ]
  [ ! -e "$START_ROW_PROBES" ]
}

@test "menu start row: System and Developer menus start on their first action" {
  run run_zsh '
    cd "$HOME/project" || exit 1
    sys-menu || exit 2
    grep -Fxq -- "--bind=load:pos(2),change:first" "$START_ROW_ARGS" || exit 3
    grep -Fxq -- "--bind=ctrl-/:toggle-preview" "$START_ROW_ARGS" || exit 4
    : > "$START_ROW_ARGS"
    dev-menu || exit 5
    grep -Fxq -- "--bind=load:pos(2),change:first" "$START_ROW_ARGS" || exit 6
    : > "$START_ROW_ARGS"
    dev-menu --multi || exit 7
    grep -Fxq -- "--bind=load:pos(2),change:first" "$START_ROW_ARGS" || exit 8
    grep -Fxq -- "--multi" "$START_ROW_ARGS" || exit 9
  '
  [ "$status" -eq 0 ]
}

@test "menu start row: the launcher begins with an action and adds no binding" {
  run run_zsh '
    cd "$HOME/project" || exit 1
    zdx-menu || exit 2
    [[ -s "$START_ROW_ARGS" ]] || exit 3
    ! grep -Fq -- "load:pos" "$START_ROW_ARGS" || exit 4
    local model=""
    model=$(_zdx_menu_model) || exit 5
    local -a rows=("${(@f)model}")
    [[ "${${rows[1]#*|}%%|*}" == dev && "${${rows[2]#*|}%%|*}" == sys ]] \
      || exit 6
    (( ${#rows[@]} == 2 )) || exit 7
  '
  [ "$status" -eq 0 ]
  [ ! -e "$START_ROW_PROBES" ]
}

@test "menu start row: menus on an older fzf open without the binding" {
  export MOCK_FZF_START_ROW=0
  run run_zsh '
    cd "$HOME/project" || exit 1
    sys-menu || exit 2
    [[ -s "$START_ROW_ARGS" ]] || exit 3
    ! grep -Fq -- "load:pos" "$START_ROW_ARGS" || exit 4
    : > "$START_ROW_ARGS"
    dev-menu || exit 5
    [[ -s "$START_ROW_ARGS" ]] || exit 6
    ! grep -Fq -- "load:pos" "$START_ROW_ARGS" || exit 7
  '
  [ "$status" -eq 0 ]
}

@test "menu start row: --after names the first action below a given row" {
  run run_zsh '
    local REPLY=""
    local -a rows=("── One ──|:|First." "  Run Task|task|Runs it." \
      "── Two ──|:|Second." "  Run Other|other|Runs it." "── Empty ──|:|Last.")
    ZDX_FZF_START_ROW=1 _zdx_fzf_start_row_option --after 3 "${rows[@]}" || exit 2
    [[ "$REPLY" == "--bind=load:pos(4),change:first" ]] || exit 3
    ZDX_FZF_START_ROW=1 _zdx_fzf_start_row_option --after 0 "${rows[@]}" || exit 4
    [[ "$REPLY" == "--bind=load:pos(2),change:first" ]] || exit 5
    # No action follows the last section row, and a malformed row is refused.
    ZDX_FZF_START_ROW=1 _zdx_fzf_start_row_option --after 5 "${rows[@]}" && exit 6
    [[ -z "$REPLY" ]] || exit 7
    ZDX_FZF_START_ROW=1 _zdx_fzf_start_row_option --after two "${rows[@]}" && exit 8
    [[ -z "$REPLY" ]] || exit 9
  '
  [ "$status" -eq 0 ]
}

# Runs one menu whose first picker selects SECTION, and checks that the menu
# reopened on the action below that section and ran nothing.
_start_row_reopens_below() {
  local menu="$1" section="$2" section_line=""
  export MOCK_FZF_SELECT="$section"
  run run_zsh "cd \"\$HOME/project\" || exit 1; $menu"
  [ "$status" -eq 0 ] || return 1
  [[ "$output" != *"Executing:"* ]] || return 1
  [ "$(<"$START_ROW_CALLS")" -eq 2 ] || return 1
  section_line=$(grep -n -F -m1 -- "$section" "$START_ROW_INPUT.1") || return 1
  section_line=${section_line%%:*}
  [ "$section_line" -gt 1 ] || return 1
  grep -Fxq -- "--bind=load:pos($((section_line + 1))),change:first" "$START_ROW_ARGS.2" \
    || return 1
  # Both pickers showed the same row snapshot.
  cmp -s "$START_ROW_INPUT.1" "$START_ROW_INPUT.2"
}

@test "menu start row: a selected System section row reopens the menu below it" {
  _start_row_reopens_below sys-menu '── Services and Processes ──'
}

@test "menu start row: a selected Developer section row reopens the menu below it" {
  _start_row_reopens_below dev-menu '── Tests ──'
}

@test "menu start row: on an older fzf a selected section row closes the menu" {
  export MOCK_FZF_START_ROW=0 MOCK_FZF_SELECT='── Services and Processes ──'
  run run_zsh 'cd "$HOME/project" || exit 1; sys-menu'
  [ "$status" -eq 0 ]
  [[ "$output" != *"Executing:"* ]]
  [ "$(<"$START_ROW_CALLS")" -eq 1 ]

  rm -f "$START_ROW_CALLS"
  export MOCK_FZF_SELECT='── Tests ──'
  run run_zsh 'cd "$HOME/project" || exit 1; dev-menu'
  [ "$status" -eq 0 ]
  [ "$(<"$START_ROW_CALLS")" -eq 1 ]
}

@test "menu start row: the telemetry menu starts on an action and treats its section alike" {
  export MOCK_FZF_SELECT='── Telemetry Analytics ──'
  run run_zsh 'sys-telemetry'
  [ "$status" -eq 0 ]
  [ "$(<"$START_ROW_CALLS")" -eq 2 ]
  grep -Fxq -- '--bind=load:pos(2),change:first' "$START_ROW_ARGS.1"
  grep -Fxq -- '--bind=load:pos(2),change:first' "$START_ROW_ARGS.2"

  rm -f "$START_ROW_CALLS"
  export MOCK_FZF_START_ROW=0
  run run_zsh 'sys-telemetry'
  [ "$status" -eq 0 ]
  [ "$(<"$START_ROW_CALLS")" -eq 1 ]
}

@test "menu start row: marked section rows never reopen the multi-select menu" {
  export MOCK_FZF_SELECT='── Tests ──'
  run run_zsh 'cd "$HOME/project" || exit 1; dev-menu --multi'
  [ "$status" -eq 0 ]
  [ "$(<"$START_ROW_CALLS")" -eq 1 ]
}
