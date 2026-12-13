# shellcheck disable=SC2016
# Helpers for the tests of caller shell options and regex match state.

# Runs one core service and checks that the caller's regex match parameters
# (MATCH, MBEGIN, MEND, match, mbegin and mend) come back as they went in:
# still holding the caller's values, or still unset.
# Usage: core_options_regex_probe SERVICE seeded|unset
core_options_regex_probe() {
  export CORE_OPTIONS_SERVICE="$1" CORE_OPTIONS_REGEX_MODE="$2"
  run_zsh '
    builtin cd -- "$HOME" || exit 80
    # Fixture preparation precedes seeding, so only the service under test is
    # allowed to determine whether caller regex state changes.
    _core_options_error() { print -ru2 -- "$*"; }
    _core_options_picker() { print -r -- selected; }
    _core_options_root() { REPLY="$TMPDIR"; }
    _core_options_available() { return 0; }
    _core_options_confirm() { REPLY=Yes; }
    local _zdx_cap_display=probe _zdx_cap_max=4096 _zdx_cap_lines=0
    local -i expected_rc=0
    case "$CORE_OPTIONS_SERVICE" in
      release-checkout)
        command mkdir -p "$HOME/version/.git"
        _zdx_probe_resolve() { REPLY="/usr/bin/$1"; }
        _zdx_probe_clt_placeholder() { return 1; }
        _zdx_probe_tool() {
          case "${(j: :)@}" in
            *--show-toplevel*) print -r -- "$HOME/version" ;;
            *--short=7*) print -r -- deadbee ;;
            *status*) return 0 ;;
            *) return 1 ;;
          esac
        }
        ;;
      reject:step-counter) expected_rc=1 ;;
      reject:confirm-name) expected_rc=3 ;;
      reject:*) expected_rc=2 ;;
    esac
    if [[ "$CORE_OPTIONS_REGEX_MODE" == seeded ]]; then
      typeset -g MATCH=caller MBEGIN=7 MEND=12
      typeset -ga match=(captured other) mbegin=(2 5) mend=(8 11)
    else
      unset MATCH MBEGIN MEND match mbegin mend
    fi
    case "$CORE_OPTIONS_SERVICE" in
      duration) _zdx_format_duration 2 ;;
      count) _zdx_count_noun 2 record ;;
      step-counter) _zdx_ui_step_counter_valid 1 2 ;;
      step-banner) COLUMNS=40 _zdx_ui_step_banner 1 2 probe ;;
      table) _zdx_ui_table --outcome-column 2 $'\''Step\tResult'\'' $'\''A\tdone'\'' ;;
      capture-args) _zdx_capture_check_args 1 ;;
      capture-redaction) _zdx_capture_line_sensitive "https://user:pass@example.invalid/" ;;
      launcher-entry) _zdx_menu_entry Demo demo Description ;;
      release-checkout) _zdx_release_checkout "$HOME/version" ;;
      reject:duration) _zdx_format_duration invalid ;;
      reject:count) _zdx_count_noun invalid record ;;
      reject:step-counter) _zdx_ui_step_counter_valid invalid 2 ;;
      reject:capture-args) _zdx_cap_max=invalid _zdx_capture_check_args 1 ;;
      reject:picker-name)
        _zdx_picker_capture --tag probe --noun Probe --error _core_options_error \
          --picker invalid --temp-root _core_options_root
        ;;
      reject:confirm-name)
        _zdx_confirm_prompt --style picker --error _core_options_error \
          --available _core_options_available --capture invalid -- "Proceed?"
        ;;
      picker:*)
        "${CORE_OPTIONS_SERVICE#picker:}" --tag probe --noun Probe \
          --error _core_options_error --picker _core_options_picker --temp-root _core_options_root
        ;;
      confirm:*)
        "${CORE_OPTIONS_SERVICE#confirm:}" --style picker --error _core_options_error \
          --available _core_options_available --capture _core_options_confirm -- "Proceed?"
        ;;
      *) exit 81 ;;
    esac > "$HOME/service.stdout" 2> "$HOME/service.stderr"
    local service_rc=$?
    (( service_rc == expected_rc )) || {
      print -r -- "service=$CORE_OPTIONS_SERVICE status=$service_rc expected=$expected_rc"
      command cat "$HOME/service.stderr"
      exit 82
    }
    if [[ "$CORE_OPTIONS_REGEX_MODE" == seeded ]]; then
      print -r -- "state=$MATCH:$MBEGIN:$MEND:${(j:,:)match}:${(j:,:)mbegin}:${(j:,:)mend}"
      [[ "$MATCH" == caller && "$MBEGIN" == 7 && "$MEND" == 12 ]] || exit 83
      [[ "${(j:,:)match}" == captured,other \
        && "${(j:,:)mbegin}" == 2,5 && "${(j:,:)mend}" == 8,11 ]] || exit 84
    else
      print -r -- "state=${+MATCH}:${+MBEGIN}:${+MEND}:${+match}:${+mbegin}:${+mend}"
      (( ! ${+MATCH} && ! ${+MBEGIN} && ! ${+MEND} \
        && ! ${+match} && ! ${+mbegin} && ! ${+mend} )) || exit 85
    fi
  '
}

# Runs PROGRAM in a shell that loaded the core in lazy mode: only the stubs of
# the public commands exist until PROGRAM calls one.
core_options_lazy_shell() {
  local program="$1"
  env -u TEST_TEMP_DIR -u BATS_TEST_DIRNAME -u ZDX_EAGER_LOAD \
    ZDX_LAZY_LOAD=1 zsh -f -c '
      emulate -R zsh
      builtin cd -- "$HOME" || exit 80
      source "$1/functions.zsh" || exit 90
      source "$2" || exit 91
    ' _ "$TEST_SUITE_ROOT" "$program"
}
