#!/usr/bin/env zsh
# =============================================================================
# Dev Common: shared UI, safety, capability, and routing helpers
# =============================================================================
#
# Loaded by dev-menu.zsh before every module under functions/dev/.
# Private helpers only; not a standalone public command.
# Project discovery uses dev-state.zsh path/identity validators at call time,
# after the suite loader completes; it never prepares a state directory.
#

if [[ -n "${_DEV_COMMON_SOURCED:-}" ]] \
  && (( ${+functions[_dev_dispatch]} && ${+functions[_dev_fzf_capture]} )); then
  typeset -g +x _DEV_COMMON_SOURCED
  return 0 2>/dev/null || exit 0
fi
unset _DEV_COMMON_SOURCED

# --- Configuration ----------------------------------------------------------
# Source time performs parameter expansion only: no external commands, no
# filesystem scans, and no network access.

typeset -g DEV_BACKUP_DIR="${DEV_BACKUP_DIR-.dev-suite-backups}"
typeset -g DEV_REPORT_DIR="${DEV_REPORT_DIR-dev-suite-reports}"
typeset -g DEV_BACKUP_RETENTION="${DEV_BACKUP_RETENTION-5}"
typeset -g DEV_SCAN_DEPTH="${DEV_SCAN_DEPTH-3}"
# DEV_SCAN_DEPTH bounds only the stack detection shown in the menu header.
# Gate applicability probes and file inventories must see an ordinary src
# layout, so they use this deeper fixed bound plus their record limits.
typeset -gi _DEV_PROJECT_CONTENT_DEPTH=32
typeset -g DEV_PYPI_TIMEOUT="${DEV_PYPI_TIMEOUT-15}"
typeset -g DEV_PYPI_RETRIES="${DEV_PYPI_RETRIES-2}"
typeset -g DEV_PYPI_JOBS="${DEV_PYPI_JOBS-8}"
# dev-update-actions: releases younger than this many days are held back when
# gh can prove their age, and each github.com query has this total deadline.
typeset -g DEV_ACTIONS_COOLDOWN_DAYS="${DEV_ACTIONS_COOLDOWN_DAYS-7}"
typeset -g DEV_ACTIONS_TIMEOUT="${DEV_ACTIONS_TIMEOUT-30}"

# Running `uvx`/`npx` downloads and executes the latest published version of a
# third-party package. That is remote code execution, so it stays opt-in.
typeset -g DEV_ALLOW_EPHEMERAL="${DEV_ALLOW_EPHEMERAL-0}"

# Per-invocation confirmation bypass. Public commands set this only from their
# own documented --yes flag and always reset it before returning.
typeset -g _DEV_AUTO_YES=0

# The last verdict for each program that an availability check inspected: a
# rejection reason, or empty. Hints read it instead of querying the host again,
# because a second query could be interrupted or answer differently.
typeset -gA _DEV_PROGRAM_VERDICTS

# --- File descriptors -------------------------------------------------------
# sysopen options for a file that exists: follow no link, do not wait on a FIFO
# and leave no descriptor to a child. Zsh has nonblock since 5.9, so a
# caller checks the file type before it opens the file.
() {
  emulate -L zsh
  typeset -g _DEV_OPEN_OPTIONS=nofollow,cloexec
  [[ "$ZSH_VERSION" != (5.<9->*|<6->.*) ]] || _DEV_OPEN_OPTIONS+=,nonblock
  typeset -g +x _DEV_OPEN_OPTIONS
}

# --- Logging primitives -----------------------------------------------------

_dev_color_enabled() {
  [[ -t 2 && -z "${NO_COLOR:-}" && "${TERM:-}" != "dumb" ]]
}

_dev_header() {
  if (( ${+functions[_zdx_ui_heading]} )); then
    _zdx_ui_heading "$1"
    return
  fi
  if _dev_color_enabled; then
    printf '\n\033[1;35m════ %s ════\033[0m\n\n' "${(V)1}" >&2
  else
    printf '\n════ %s ════\n\n' "${(V)1}" >&2
  fi
}

_dev_success() {
  if _dev_color_enabled; then
    printf '\033[1;32m✔ %s\033[0m\n' "${(V)1}" >&2
  else
    printf '✔ %s\n' "${(V)1}" >&2
  fi
}

_dev_warn() {
  if _dev_color_enabled; then
    printf '\033[1;33m⚠ %s\033[0m\n' "${(V)1}" >&2
  else
    printf '⚠ %s\n' "${(V)1}" >&2
  fi
}

_dev_info() {
  if _dev_color_enabled; then
    printf '\033[0;36m➜ %s\033[0m\n' "${(V)1}" >&2
  else
    printf '➜ %s\n' "${(V)1}" >&2
  fi
}

_dev_error() {
  if _dev_color_enabled; then
    printf '\033[1;31m✘ %s\033[0m\n' "${(V)1}" >&2
  else
    printf '✘ %s\n' "${(V)1}" >&2
  fi
}

_dev_dim() {
  if _dev_color_enabled; then
    printf '\033[0;90m  %s\033[0m\n' "${(V)1}" >&2
  else
    printf '  %s\n' "${(V)1}" >&2
  fi
}

_dev_debug() {
  [[ "${DEV_SUITE_DEBUG:-0}" == "1" ]] || return 0
  if _dev_color_enabled; then
    printf '\033[0;90m  [debug] %s\033[0m\n' "${(V)1}" >&2
  else
    printf '  [debug] %s\n' "${(V)1}" >&2
  fi
}

_dev_blank() { print -u2 -r -- ""; }

# Render control characters visibly before including external data in UI text.
_dev_display_escape() {
  print -r -- "${(V)1}"
}

# --- Command output services -------------------------------------------------
# docs/output-spec.md owns the vocabulary and rendering. Each wrapper checks
# the core service at call time and keeps a plain fallback, so a standalone
# source of this suite still works without functions.zsh.

# REPLY: "<count> <noun>". Usage: _dev_count_noun <count> <singular> [plural]
_dev_count_noun() {
  if (( ${+functions[_zdx_count_noun]} )); then
    _zdx_count_noun "$@"
    return
  fi
  local count="${1:-}" singular="${2:-}" plural="${3:-${2:-}s}"
  [[ "$count" == <-> && -n "$singular" ]] || return 2
  if (( count == 1 )); then REPLY="1 $singular"; else REPLY="$count $plural"; fi
}

# REPLY: one display duration. Usage: _dev_duration_label <seconds>
_dev_duration_label() {
  if (( ${+functions[_zdx_format_duration]} )); then
    _zdx_format_duration "${1:-0}"
    return
  fi
  local -i seconds="${${1:-0}%%.*}"
  REPLY="${seconds}s"
}

# Aligned columns from TAB-separated rows; plain lines when a row is rejected.
# Usage: _dev_table [--outcome-column N] <header-tsv> [row-tsv...]
_dev_table() {
  if (( ${+functions[_zdx_ui_table]} )); then
    _zdx_ui_table "$@" && return 0
  fi
  [[ "${1:-}" == --outcome-column ]] && shift 2
  local table_row
  for table_row in "$@"; do
    _dev_dim "${table_row//$'\t'/  }"
  done
}

# A labelled fact through the core key-value service.
# Usage: _dev_label <key> <value>
_dev_label() {
  if (( ${+functions[_zdx_ui_label]} )); then
    _zdx_ui_label "${1-}" "${2-}"
    return
  fi
  printf '  %-18s %s\n' "${(V)${1-}%:}:" "${(V)2-}" >&2
}

# A report sub-heading through the core service.
# Usage: _dev_section [--first] <title>
_dev_section() {
  if (( ${+functions[_zdx_ui_section]} )); then
    _zdx_ui_section "$@"
    return
  fi
  local gap=$'\n'
  if [[ "${1:-}" == --first ]]; then
    gap=""
    shift
  fi
  printf '%s▸ %s\n' "$gap" "${(V)${1:-}}" >&2
}

# Usage: _dev_step_banner <index> <total> <label>
_dev_step_banner() {
  if (( ${+functions[_zdx_ui_step_banner]} )); then
    _zdx_ui_step_banner "$@"
    return
  fi
  [[ "${1:-}" == --first ]] && shift
  _dev_info "[${1:-?}/${2:-?}] ${3:-}"
}

# Usage: _dev_step_result <index> <total> <label> <outcome> <detail> <seconds>
_dev_step_result() {
  if (( ${+functions[_zdx_ui_step_result]} )); then
    _zdx_ui_step_result "$@"
    return
  fi
  local REPLY
  _dev_duration_label "${6:-0}"
  _dev_dim "${3:-}: ${4:-done}${5:+ — $5} ($REPLY)"
}

# >>> zdx-primitive catch-interrupt
# Runs one command in the current shell. Ctrl-C ends that command at once, as
# anywhere in Zsh, and gives it status 130 instead of ending its callers too.
# Only a return from the always block resets the loop breaks that come with the
# signal, and its status is ignored, so a variable carries the interruption.
_dev_catch_interrupt() {
  local -i zci_rc=0 zci_stopped=0
  () {
    { "$@" } always {
      if (( TRY_BLOCK_INTERRUPT )); then
        TRY_BLOCK_INTERRUPT=0
        zci_stopped=1
        return
      fi
    }
  } "$@" || zci_rc=$?
  (( zci_stopped )) && return 130
  return $zci_rc
}
# <<< zdx-primitive catch-interrupt

# >>> zdx-primitive pipe-producer
# Runs the first command of a pipeline that ends in a shell function. Zsh 5.8.1
# takes its exit status 130 or 131 for a signal and abandons the caller before
# it reads pipestatus. There, 194 stands for 130 and 195 for 131.
# Usage: _dev_pipe_producer <command> [arguments...] | <function>
_dev_pipe_producer() {
  local -i zpp_rc=0
  "$@" || zpp_rc=$?
  (( zpp_rc != 130 && zpp_rc != 131 )) || (( zpp_rc += 64 ))
  return $zpp_rc
}
# <<< zdx-primitive pipe-producer

# Runs one step in the current shell; reply=(outcome detail seconds). It never
# redirects the step's input or output, so a child can still confirm its exact
# targets on the terminal.
_dev_step_exec() {
  if (( ${+functions[_zdx_step_exec]} )); then
    _zdx_step_exec "$@"
    return
  fi
  (( $# > 0 )) || { reply=(); return 2; }
  local _DEV_STEP_OUTCOME="" _DEV_STEP_DETAIL=""
  local -i _DEV_STEP_SHELL=$ZSH_SUBSHELL
  local -i _dev_step_started=$SECONDS _dev_step_rc=0
  _dev_catch_interrupt "$@" || _dev_step_rc=$?
  local _dev_step_outcome="${_DEV_STEP_OUTCOME:-done}"
  local _dev_step_detail="$_DEV_STEP_DETAIL"
  case $_dev_step_rc in
    0) ;;
    130|143)
      case "$_dev_step_outcome" in
        failed|blocked|interrupted|timed-out) ;;
        *) _dev_step_detail="" ;;
      esac
      [[ -n "$_dev_step_detail" ]] || _dev_step_detail="status $_dev_step_rc"
      _dev_step_outcome=interrupted
      ;;
    *)
      case "$_dev_step_outcome" in
        failed|blocked|interrupted|timed-out) ;;
        *)
          _dev_step_outcome=failed
          (( _dev_step_rc == 124 )) && _dev_step_outcome=timed-out
          _dev_step_detail="status $_dev_step_rc"
          ;;
      esac
      ;;
  esac
  reply=("$_dev_step_outcome" "$_dev_step_detail" "$(( SECONDS - _dev_step_started ))")
  return $_dev_step_rc
}

# Records a terminal outcome for an enclosing aggregate step, or prints the
# standalone message when there is none. Failure paths normally pass no
# message because the command already printed its diagnostics.
# Usage: _dev_report_result <outcome> <detail> [standalone-message]
_dev_report_result() {
  local outcome="${1:-}" detail="${2:-}" message="${3:-}"
  case "$outcome" in
    updated|current|done|passed|delegated|planned|skipped|not-run\
      |failed|blocked|interrupted|timed-out) ;;
    *) return 2 ;;
  esac
  detail="${detail//[[:cntrl:]]/ }"
  (( ${#detail} > 160 )) && detail="${detail[1,159]}…"
  # Only the check callback's own shell can export a captured skip. A later
  # non-skip report clears an earlier skip; nested subshell reports cannot.
  if (( ${+_DEV_CHECK_RESULT_SHELL} )) \
    && (( _DEV_CHECK_RESULT_SHELL == ZSH_SUBSHELL )); then
    _DEV_CHECK_RESULT_OUTCOME=none
    _DEV_CHECK_RESULT_DETAIL=-
    if [[ "$outcome" == skipped ]]; then
      _DEV_CHECK_RESULT_OUTCOME=skipped
      _DEV_CHECK_RESULT_DETAIL="${detail:-not applicable}"
      return 0
    fi
  fi
  if (( ${+functions[_zdx_step_report]} )); then
    local -i report_rc=0
    _zdx_step_report "$outcome" "$detail" || report_rc=$?
    (( report_rc == 0 )) && return 0
    (( report_rc == 1 )) || return 2
  elif (( ${+_DEV_STEP_SHELL} )) && (( _DEV_STEP_SHELL == ZSH_SUBSHELL )); then
    _DEV_STEP_OUTCOME="$outcome"
    _DEV_STEP_DETAIL="$detail"
    return 0
  fi
  [[ -n "$message" ]] || return 0
  case "$outcome" in
    updated|current|done|passed) _dev_success "$message" ;;
    failed|blocked|interrupted|timed-out) _dev_error "$message" ;;
    *) _dev_info "$message" ;;
  esac
}

# Prints a dim detail line only when ZDX_VERBOSE=1.
_dev_verbose_dim() {
  [[ "${ZDX_VERBOSE:-0}" == 1 ]] || return 0
  _dev_dim "${1:-}"
}

# Renders an aggregate summary from "label<TAB>outcome<TAB>seconds<TAB>detail"
# records through the core service; seconds may be empty. A nested aggregate
# prints no table (docs/output-spec.md).
# Usage: _dev_print_step_summary <title> <record>...
_dev_print_step_summary() {
  if (( ${+functions[_zdx_ui_step_summary]} )); then
    _zdx_ui_step_summary "$@" && return 0
  fi
  local title="${1:-Summary}"
  shift
  local REPLY record time_label
  local -a fields=() rows=()
  for record in "$@"; do
    fields=("${(@ps:\t:)record}")
    time_label=""
    if [[ -n "${fields[3]:-}" ]]; then
      _dev_duration_label "${fields[3]}"
      time_label="$REPLY"
    fi
    rows+=("${fields[1]:-}"$'\t'"${fields[2]:-done}"$'\t'"$time_label"$'\t'"${fields[4]:-}")
  done
  _dev_header "$title"
  _dev_table --outcome-column 2 $'Step\tResult\tTime\tDetail' "${rows[@]}"
}

# Runs "$@" with closed stdin and its output captured privately. Only a failure
# replays a bounded, escaped, credential-redacted tail; ZDX_VERBOSE=1 streams
# the output live instead. <display> is the readable command announced before
# it runs. Returns the command's status.
# Usage: _dev_run_captured <display> <cmd> [args...]
_dev_run_captured() {
  local display="${1:-}"
  shift
  [[ -n "$display" ]] && (( $# > 0 )) || return 2
  if (( ${+functions[_zdx_run_captured]} )); then
    _zdx_run_captured "$display" "" "" "$@"
    return
  fi
  # Standalone fallback without the core: announce and stream the command.
  _dev_dim "\$ $display"
  ( "$@" ) </dev/null >&2
}

# True inside an aggregate step unless ZDX_VERBOSE=1: detail that the step's
# result line already conveys is then omitted.
_dev_step_quiet() {
  (( ${+functions[_zdx_step_active]} )) && _zdx_step_active \
    && [[ "${ZDX_VERBOSE:-0}" != 1 ]]
}

# Prints an explanatory note in a standalone run. Inside an aggregate step it
# appears only with ZDX_VERBOSE=1, because the aggregate plan already states it.
_dev_note() {
  if (( ${+functions[_zdx_step_active]} )) && _zdx_step_active; then
    _dev_verbose_dim "${1:-}"
    return 0
  fi
  _dev_info "${1:-}"
}

# REPLY: a display-only command line for _dev_run_captured.
# Usage: _dev_command_display <argv...>
_dev_command_display() {
  if (( ${+functions[_zdx_ui_command_display]} )); then
    _zdx_ui_command_display "$@"
    return
  fi
  REPLY="${(j: :)@}"
}

# --- Timing -----------------------------------------------------------------
# The core runtime owns _timed. A standalone source of this suite must not
# depend on it, and it must never define a competing global implementation.

_dev_timed() {
  local label="$1"
  shift

  if typeset -f _timed &>/dev/null; then
    _timed "$label" "$@"
  else
    "$@"
  fi
}

# Runs one public step with the options of the caller of its aggregate, so an
# override behaves as it does in a direct dispatch. The aggregate saved the
# listing of `set +o` in _DEV_CALLER_OPTIONS on entry: a caller's local named
# options would hide the parameter of that name. A subshell turns off job
# control and the line editor. The listing comes from one and a captured step
# runs in one, so both stay as they are. Only different options are assigned,
# because zsh refuses to set some of them. The inner scope takes them, and
# LOCAL_OPTIONS gives the aggregate its own back on return.
# Usage: _dev_call_step <command> [arguments...]
_dev_call_step() {
  local _dev_line _dev_option
  local -a _dev_set=() _dev_unset=()
  for _dev_line in "${(@f)_DEV_CALLER_OPTIONS[1]}"; do
    _dev_option="${_dev_line##* }"
    case "$_dev_line" in
      *" "(monitor|zle)) ;;
      "set -o "*) [[ -o "$_dev_option" ]] || _dev_set+=("$_dev_option") ;;
      "set +o "*) [[ ! -o "$_dev_option" ]] || _dev_unset+=("$_dev_option") ;;
    esac
  done
  () {
    [[ -z "${_dev_unset[*]}" ]] || unsetopt "${_dev_unset[@]}"
    [[ -z "${_dev_set[*]}" ]] || setopt "${_dev_set[@]}"
    "$@"
  } "$@"
}

# --- Prompts ----------------------------------------------------------------

# Confirmation gate for mutating work.
#
# Status:
#   0  the user confirmed, or _DEV_AUTO_YES is set from a documented --yes flag
#   1  the user declined; a declined confirmation is a cancellation, not an error
#   2  no terminal is attached, so no confirmation can be obtained
#
# Asks one yes/no question through the core _zdx_confirm_prompt, or its
# generated copy below in a shell without the core: 0 yes, 1 no, 2 no
# terminal, 3 picker failure.
_dev_confirm_ask() {
  local -a zcp_options=(--style picker --error _dev_error --capture _dev_fzf_capture)
  # An fzf that ZDX must not run counts as missing here too.
  _dev_have_command fzf || zcp_options=(--style line --error _dev_error)
  if (( ${+functions[_zdx_confirm_prompt]} )); then
    _zdx_confirm_prompt "${zcp_options[@]}" -- "$@"
  else
    _dev_confirm_prompt "${zcp_options[@]}" -- "$@"
  fi
}

# >>> zdx-primitive confirm-prompt
# Asks one yes/no question on the terminal and returns 0 for yes, 1 for a
# decline or a cancelled picker, 2 when no terminal can answer (stdin or
# stderr is not a terminal, or input ended), and 3 when the picker failed.
# Line/key reads preserve returned interruption statuses 130 and 143.
# Only an exact Yes, or y or Y, confirms. --style picker offers No and Yes in
# an fzf picker through the given capture function when fzf is installed and
# otherwise asks for a line; --style line asks `? PROMPT [y/N]:` and reads a
# line; --style key reads a single key. --available names a suite function
# that replaces the terminal test. Generated copies in the suite common files
# keep a suite working without the core; `just sync-primitives` writes them.
# Usage: _dev_confirm_prompt --style picker|line|key --error FUNCTION \
#          [--capture FUNCTION] [--available FUNCTION] -- PROMPT
_dev_confirm_prompt() {
  emulate -L zsh
  unsetopt force_float
  local MATCH="" MBEGIN=0 MEND=0
  local -a match=() mbegin=() mend=()
  local zcp_style="" zcp_error_function="" zcp_capture_function=""
  local zcp_available_function=""
  while (( $# > 0 )); do
    (( $# >= 2 )) || [[ "$1" == -- ]] || return 3
    case "$1" in
      --style) zcp_style="${2-}"; shift 2 ;;
      --available) zcp_available_function="${2-}"; shift 2 ;;
      --error) zcp_error_function="${2-}"; shift 2 ;;
      --capture) zcp_capture_function="${2-}"; shift 2 ;;
      --) shift; break ;;
      *) return 3 ;;
    esac
  done
  local zcp_prompt="${1:-Proceed?}"
  [[ "$zcp_style" == (picker|line|key) \
    && "$zcp_error_function" =~ '^_[a-z0-9_]+$' ]] \
    && (( ${+functions[$zcp_error_function]} )) || return 3
  if [[ "$zcp_style" == picker ]]; then
    [[ "$zcp_capture_function" =~ '^_[a-z0-9_]+$' ]] \
      && (( ${+functions[$zcp_capture_function]} )) || return 3
  fi
  if [[ -n "$zcp_available_function" ]]; then
    [[ "$zcp_available_function" =~ '^_[a-z0-9_]+$' ]] \
      && (( ${+functions[$zcp_available_function]} )) || return 3
    "$zcp_available_function" || return 2
  else
    [[ -t 0 && -t 2 ]] || return 2
  fi

  if [[ "$zcp_style" == picker ]] && whence -p fzf &>/dev/null; then
    local REPLY="" zcp_answer=""
    local -i zcp_picker_rc=0
    "$zcp_capture_function" \
      --height=20% \
      --layout=reverse \
      --border=rounded \
      --pointer='▶' \
      --preview='' \
      --preview-window=hidden \
      --header='Up/Down navigate | Enter confirm | Esc cancel' \
      "--prompt=${(V)zcp_prompt} > " \
      < <(print -rl -- No Yes) || zcp_picker_rc=$?
    zcp_answer="$REPLY"
    if (( zcp_picker_rc == 0 )); then
      case "$zcp_answer" in
        Yes) return 0 ;;
        No|"") return 1 ;;
      esac
      "$zcp_error_function" "fzf returned an answer outside the confirmation choices."
      return 3
    fi
    (( zcp_picker_rc == 1 || zcp_picker_rc == 130 )) && return 1
    "$zcp_error_function" "fzf failed while requesting confirmation (exit $zcp_picker_rc)."
    return 3
  fi

  if [[ -z "${NO_COLOR:-}" && "${TERM:-}" != dumb && -t 2 ]]; then
    printf '\033[1;33m? %s [y/N]: \033[0m' "${(V)zcp_prompt}" >&2
  else
    printf '? %s [y/N]: ' "${(V)zcp_prompt}" >&2
  fi
  local zcp_reply=""
  local -i zcp_read_rc=0
  if [[ "$zcp_style" == key ]]; then
    read -r -k 1 -u 0 zcp_reply || zcp_read_rc=$?
    if (( zcp_read_rc != 0 )); then
      print -u2 -r -- ""
      (( zcp_read_rc == 130 || zcp_read_rc == 143 )) && return $zcp_read_rc
      return 2
    fi
    print -u2 -r -- ""
  else
    IFS= read -r zcp_reply || zcp_read_rc=$?
    if (( zcp_read_rc != 0 )); then
      (( zcp_read_rc == 130 || zcp_read_rc == 143 )) && return $zcp_read_rc
      return 2
    fi
  fi
  [[ "$zcp_reply" == [Yy] ]]
}
# <<< zdx-primitive confirm-prompt

# Callers MUST distinguish 1 from 2: a decline returns 0 from the public
# command, while "cannot prompt" fails closed and names the flag to pass.
_dev_confirm() {
  local prompt="${1:-Proceed?}"
  if (( _DEV_AUTO_YES )); then
    _dev_debug "Auto-confirmed: $prompt"
    return 0
  fi
  _dev_confirm_ask "$prompt"
}

# Runs a confirmation in the current shell and sets REPLY to "confirmed",
# "declined", or "unavailable". Callers copy REPLY immediately; the helper
# emits no stdout. A broken picker or interruption is not a decision.
_dev_confirm_outcome() {
  local prompt="$1"
  local -i confirm_status=0
  REPLY=""

  _dev_confirm "$prompt" || confirm_status=$?

  case "$confirm_status" in
    0) REPLY="confirmed" ;;
    1) REPLY="declined" ;;
    2) REPLY="unavailable" ;;
    *) return $confirm_status ;;
  esac
  return 0
}

# --- Host platform ----------------------------------------------------------
# Platform branches read facts that tests can pin: OSTYPE, which Zsh lets a
# caller assign, and the WSL detector below, which a test may replace. None of
# these probes runs a program that could prompt or open a dialog.

_dev_host_is_darwin() {
  [[ "${OSTYPE:-}" == darwin* ]]
}

# REPLY: wsl1 or wsl2 when Linux runs under WSL; status 1 otherwise. The
# evidence includes the WSL session variables, the interop
# registration, or a Microsoft kernel release. WSL1 has no Linux kernel and
# always reports a synthetic release ending in "-Microsoft"; any other WSL
# evidence, including a custom WSL2 kernel, means WSL2. The optional argument
# replaces /proc for fixtures.
_dev_host_wsl_version() {
  local proc_root="${1:-/proc}"
  local kernel_release=""
  REPLY=""
  [[ "${OSTYPE:-}" == linux* ]] || return 1

  if [[ -f "$proc_root/sys/kernel/osrelease" \
    && -r "$proc_root/sys/kernel/osrelease" ]]; then
    kernel_release=$(<"$proc_root/sys/kernel/osrelease") 2>/dev/null \
      || kernel_release=""
  fi
  if [[ -z "${WSL_DISTRO_NAME:-}" && -z "${WSL_INTEROP:-}" \
    && ! -e "$proc_root/sys/fs/binfmt_misc/WSLInterop" \
    && ! -e "$proc_root/sys/fs/binfmt_misc/WSLInterop-late" \
    && "${kernel_release:l}" != *microsoft* ]]; then
    return 1
  fi

  if [[ "$kernel_release" == *-Microsoft ]]; then
    REPLY="wsl1"
  else
    REPLY="wsl2"
  fi
  return 0
}

# True when <path> lies on a Windows drive that WSL mounts at /mnt/<drive>
# (DrvFs), literally or after its symbolic links are resolved.
_dev_path_on_windows_drive() {
  local target_path="${1:-}"
  [[ -n "$target_path" ]] || return 1
  local resolved_path="${target_path:P}"
  [[ "$target_path" == /mnt/[a-zA-Z] || "$target_path" == /mnt/[a-zA-Z]/* \
    || "$resolved_path" == /mnt/[a-zA-Z] || "$resolved_path" == /mnt/[a-zA-Z]/* ]]
}

# True on macOS when <path> is the /usr/bin/git or /usr/bin/python3 Command
# Line Tools shim while xcode-select reports no developer directory. Running
# that shim opens an installation dialog instead of the tool, so it is never
# probed. The standalone loader performs the same platform check.
_dev_clt_placeholder() {
  emulate -L zsh
  local tool_name="${1:-}"
  local tool_path="${2:-}"
  local developer_dir=""

  _dev_host_is_darwin || return 1
  [[ "$tool_name" == (python|python3.<->) ]] && tool_name=python3
  [[ "$tool_name" == git || "$tool_name" == python3 ]] || return 1
  [[ "$tool_path" == "/usr/bin/$tool_name" || "$tool_path" -ef "/usr/bin/$tool_name" ]] \
    || return 1
  local -i probe_status=0
  developer_dir=$(_dev_run_with_timeout 5 xcode-select -p </dev/null 2>/dev/null) \
    || probe_status=$?
  (( probe_status == 130 || probe_status == 143 )) && return "$probe_status"
  (( probe_status )) && return 0
  developer_dir="${developer_dir%%$'\n'*}"
  [[ -n "$developer_dir" && -d "$developer_dir" ]] && return 1
  return 0
}

# Status 0 when the PATH program <path> for <name> must not be used, with the
# reason in REPLY: `placeholder` for a macOS Command Line Tools placeholder,
# `windows` for a Windows program that WSL reaches through the appended
# Windows PATH, such as npm's extension-less markdownlint launcher, or
# `writable` for an fzf that any user can write. Status 130 or 143 means the
# placeholder probe was interrupted.
_dev_command_unusable() {
  local tool_name="${1:-}"
  local tool_path="${2:-}"
  REPLY=""

  local -i placeholder_status=0
  _dev_clt_placeholder "$tool_name" "$tool_path" || placeholder_status=$?
  (( placeholder_status > 1 )) && return "$placeholder_status"
  if (( placeholder_status == 0 )); then
    REPLY="placeholder"
    return 0
  fi
  if { _dev_path_on_windows_drive "$tool_path" \
      || [[ "${tool_path:l}" == *.exe || "${tool_path:P:l}" == *.exe ]]; } \
    && _dev_host_wsl_version; then
    REPLY="windows"
    return 0
  fi
  # ZDX hands its menu and confirmations to fzf, so a program that any user can
  # write counts as missing, as in System.
  if [[ "$tool_name" == fzf ]]; then
    local -A picker_state=()
    if ! zmodload -F zsh/stat b:zstat 2>/dev/null \
      || ! zstat -H picker_state -- "$tool_path" 2>/dev/null \
      || (( picker_state[mode] & 8#2 )); then
      REPLY="writable"
      return 0
    fi
  fi
  return 1
}

# REPLY: the absolute path of the program that PATH selects for <name>. Status
# 1 when none does. The commands table answers without a fork, but Zsh keeps a
# program that moved in it and leaves out a program installed later.
_dev_path_program() {
  REPLY=""
  # Zsh also leaves out relative entries, such as node_modules/.bin, and
  # entries with .., and filling the table then changes what the caller runs.
  # The table can name a directory, which whence passes over.
  [[ ":$PATH:" == *:[^/]* || ":$PATH:" == */..[/:]* ]] \
    || REPLY="${commands[$1]-}"
  [[ -f "$REPLY" && -x "$REPLY" ]] || REPLY=$(whence -p -- "$1" 2>/dev/null)
  [[ -n "$REPLY" ]] || return 1
  [[ "$REPLY" == /* ]] || REPLY="${PWD%/}/${REPLY#./}"
}

# Status-only availability of an external tool for detection. ZDX runs tools
# as programs, so a shell function or alias of the name does not count, except
# for fzf, whose function wraps the pickers. A PATH program that
# _dev_command_unusable rejects counts as missing. REPLY is preserved.
_dev_have_command() {
  local tool_name="${1:-}"
  [[ -n "$tool_name" ]] || return 1
  command -v "$tool_name" &>/dev/null || return 1

  local REPLY=""
  if ! _dev_path_program "$tool_name"; then
    [[ "$tool_name" == fzf ]] && (( ${+functions[fzf]} ))
    return
  fi
  local tool_path="$REPLY"
  local -i unusable_status=0
  _dev_command_unusable "$tool_name" "$tool_path" || unusable_status=$?
  (( unusable_status > 1 )) && return "$unusable_status"
  _DEV_PROGRAM_VERDICTS[$tool_path]="$REPLY"
  (( unusable_status == 1 ))
}

# REPLY: the absolute path of the installed program <name>, past any alias,
# function or builtin, so a caller runs exactly what was checked. Status 1
# when there is none or _dev_command_unusable rejects it.
_dev_external_command() {
  local tool_name="${1:-}"
  REPLY=""
  _dev_have_command "$tool_name" || return $?
  _dev_path_program "$tool_name"
}

# Explains why an installed <name> cannot be used. Status 1 prints nothing:
# the tool is absent or usable.
_dev_command_unusable_hint() {
  local tool_name="${1:-}"
  local REPLY=""
  _dev_path_program "$tool_name" || return 1
  local tool_path="$REPLY"

  if (( ${+_DEV_PROGRAM_VERDICTS[$tool_path]} )); then
    REPLY="${_DEV_PROGRAM_VERDICTS[$tool_path]}"
  else
    _dev_command_unusable "$tool_name" "$tool_path" || return 1
  fi
  case "$REPLY" in
    windows)
      _dev_info \
        "$tool_name on PATH is a Windows program: $tool_path"
      _dev_info "Install a Linux $tool_name inside WSL."
      ;;
    placeholder)
      _dev_info \
        "$tool_path is the Apple Command Line Tools placeholder; it was not run because it opens an installation dialog."
      _dev_info "Install Apple's tools with: xcode-select --install"
      ;;
    writable)
      _dev_info "Any user can write $tool_path, so ZDX does not run it."
      _dev_info "Remove that permission with: chmod -- o-w ${(q-)tool_path}"
      ;;
    *) return 1 ;;
  esac
  return 0
}

# On WSL, a Windows drive (DrvFs at /mnt/<drive>) reports every file as mode
# 777 unless DrvFs metadata is enabled, so a private state file, workspace, or
# write directory can never be proven there. Callers keep refusing; this adds
# the reason and the two supported remedies after their refusal.
_dev_drvfs_mode_hint() {
  local target_path="${1:-}"
  local REPLY
  _dev_path_on_windows_drive "$target_path" || return 0
  _dev_host_wsl_version || return 0

  _dev_info \
    "This path is on a Windows drive (DrvFs), which reports every file as mode 777 unless metadata is enabled."
  _dev_info \
    "Work in a clone under your Linux home (~), or add options = \"metadata,umask=22,fmask=11\" under [automount] in /etc/wsl.conf, then run: wsl.exe --shutdown"
}

# --- Bounded execution ------------------------------------------------------

# Runs one external program with a deadline: status 124 on timeout, 2 for
# invalid arguments, and 127 when the program is not on PATH. The program is
# resolved to its absolute path, so a shell function or alias of the same name
# never runs. The core _zdx_run_with_timeout owns the portable implementation,
# including a Zsh watchdog for hosts without timeout, such as stock macOS.
# When this suite is sourced without the core, timeout or gtimeout is
# required and the command fails closed without either.
# Usage: _dev_run_with_timeout <seconds> <program> [argument...]
_dev_run_with_timeout() {
  local seconds="${1-}"
  shift 2>/dev/null
  [[ "$seconds" == <1-600> && ${#seconds} -le 3 ]] && (( $# > 0 )) \
    || return 2
  local program="$1"
  shift
  if [[ "$program" != /* ]]; then
    local REPLY=""
    _dev_path_program "$program" || return 127
    program="$REPLY"
  fi
  [[ -x "$program" ]] || return 127

  if (( ${+functions[_zdx_run_with_timeout]} )); then
    _zdx_run_with_timeout "$seconds" "$program" "$@"
    return
  fi
  local candidate="" timeout_command=""
  for candidate in timeout gtimeout; do
    timeout_command=$(whence -p -- "$candidate" 2>/dev/null) \
      || timeout_command=""
    [[ "$timeout_command" == /* && -x "$timeout_command" ]] || continue
    command "$timeout_command" -k 2s "${seconds}s" "$program" "$@"
    return
  done
  _dev_error \
    "Bounded Developer commands need timeout or gtimeout when the ZDX core is not loaded."
  return 1
}

# --- Dependency and context checks ------------------------------------------

# Validates an unsigned decimal configuration value without evaluating
# arbitrary parameter content as an arithmetic expression.
_dev_validate_bounded_integer() {
  local variable_name="$1"
  local value="$2"
  local -i minimum="$3"
  local -i maximum="$4"

  if [[ -z "$value" || "$value" != <-> \
    || ${#value} -gt ${#maximum} ]]; then
    _dev_error \
      "$variable_name must be an integer from $minimum through $maximum."
    return 1
  fi

  local -i numeric_value
  numeric_value=$(( 10#$value ))
  if (( numeric_value < minimum || numeric_value > maximum )); then
    _dev_error \
      "$variable_name must be an integer from $minimum through $maximum."
    return 1
  fi
  return 0
}

_dev_validate_scan_depth() {
  _dev_validate_bounded_integer DEV_SCAN_DEPTH "$DEV_SCAN_DEPTH" 1 32
}

_dev_validate_allow_ephemeral() {
  if [[ "$DEV_ALLOW_EPHEMERAL" != "0" \
    && "$DEV_ALLOW_EPHEMERAL" != "1" ]]; then
    _dev_error "DEV_ALLOW_EPHEMERAL must be either 0 or 1."
    return 1
  fi
  return 0
}

# Help is an exclusive mode. Check it before the command can return early
# with usage, interpret a value, or pass the remaining arguments to a tool.
_dev_validate_help_alone() {
  emulate -L zsh
  (( $# > 1 )) || return 0
  local option
  for option in "$@"; do
    case "$option" in
      -h|--help)
        _dev_error "$option must be the only argument."
        return 2
        ;;
    esac
  done
  return 0
}

# Closed option parsers treat an explicit empty argument as an operand.
_dev_argument_error() {
  if [[ "$2" == -* ]]; then
    _dev_error "Unknown option: $2"
  else
    _dev_error "$1 accepts no positional arguments."
  fi
}

# Parses the complete argument vector for a command that accepts no operands.
# Sets REPLY to `run` or `help`; malformed arity always fails before a caller
# performs capability, filesystem, or UI probes.
_dev_parse_no_arguments() {
  local command_name="${1:-}"
  REPLY=""

  if [[ -z "$command_name" ]]; then
    _dev_error "An argument-free command name is required."
    return 2
  fi
  shift
  _dev_validate_help_alone "$@" || return 2

  if (( $# == 0 )); then
    REPLY="run"
    return 0
  fi

  if [[ "$1" == (-h|--help) ]]; then
    REPLY="help"
    return 0
  fi

  _dev_error "$command_name accepts no arguments."
  return 2
}

_dev_require_command() {
  local command_name="$1"

  # The public function has already parsed its arguments by the time it asks
  # for an operational dependency. This dynamically scoped gate preserves the
  # central metadata check without probing before the public parser.
  if [[ -n "${_DEV_DISPATCH_COMMAND:-}" ]] \
    && (( ! ${_DEV_DISPATCH_DEPS_CHECKED:-0} )); then
    _DEV_DISPATCH_DEPS_CHECKED=1
    _dev_verify_deps "$_DEV_DISPATCH_COMMAND" || return $?
  fi

  local -i lookup_status=0
  _dev_have_command "$command_name" || lookup_status=$?
  (( lookup_status > 1 )) && return "$lookup_status"
  if (( lookup_status )); then
    # A function or alias alone explains why a name that answers is missing.
    local REPLY=""
    if command -v "$command_name" &>/dev/null \
      && ! _dev_path_program "$command_name"; then
      _dev_error "$command_name is not installed as a program."
    else
      _dev_error "$command_name not found."
    fi
    _dev_command_unusable_hint "$command_name" \
      || _dev_info "Install $command_name with the package manager for this host."
    return 1
  fi
}

# _dev_require_command for a caller that runs the program: REPLY is its
# absolute path, and a shell function of the same name does not count.
_dev_require_external() {
  local tool_name="$1"
  _dev_require_command "$tool_name" || return $?
  _dev_external_command "$tool_name" && return 0
  _dev_error "$tool_name is not installed as a program."
  return 1
}

_dev_require_file() {
  local file_name="$1"
  if [[ ! -f "$file_name" ]]; then
    _dev_error "No $file_name found in $PWD."
    return 1
  fi
}

# Passive executable identity for the opt-in installed-only preview policy.
# Preserve the invocation path: resolving a venv Python symlink in argv loses
# sys.prefix. Inspect both the link and its target without running either.
_dev_preview_exec_snapshot() {
  emulate -L zsh
  local executable="${1:-}" resolved directory signature="" item
  local -A state=()
  REPLY=""
  [[ "$executable" == /* && "$executable" != *[[:cntrl:]]* \
    && "${executable:a}" == "$executable" ]] || return 1
  zmodload -F zsh/stat b:zstat 2>/dev/null || return 1
  resolved="${executable:A}"
  for item in "$executable" "$resolved"; do
    state=()
    zstat -LH state -- "$item" 2>/dev/null || return 1
    [[ "${state[uid]}" == 0 || "${state[uid]}" == "$EUID" ]] || return 1
    if [[ -L "$item" ]]; then
      (( (state[mode] & 8#170000) == 8#120000 )) || return 1
    else
      [[ -f "$item" && -x "$item" ]] \
        && (( (state[mode] & 8#170000) == 8#100000 )) \
        && _dev_owner_only_write "${state[uid]}" "${state[gid]}" \
          "${state[mode]}" || return 1
    fi
    signature+="${item}:${state[device]}:${state[inode]}:${state[mode]}:${state[uid]}:${state[gid]}:${state[size]}:${state[mtime]}:${state[ctime]}:${state[link]-}"$'\n'
    directory="${item:h}"
    while true; do
      state=()
      zstat -H state -- "$directory" 2>/dev/null || return 1
      [[ -d "$directory" \
        && ( "${state[uid]}" == 0 || "${state[uid]}" == "$EUID" ) ]] \
        || return 1
      if ! _dev_owner_only_write "${state[uid]}" "${state[gid]}" \
        "${state[mode]}"; then
        [[ "${state[uid]}" == 0 ]] \
          && (( state[mode] & 8#1000 )) || return 1
      fi
      # Directory timestamps change when an unrelated sibling is created.
      signature+="${directory}:${state[device]}:${state[inode]}:${state[mode]}:${state[uid]}:${state[gid]}"$'\n'
      [[ "$directory" == / ]] && break
      directory="${directory:h}"
    done
  done
  REPLY="$signature"
}

# Bind each preview executable's link, target, trusted ancestors and bytes
# before qualification and recheck before every later qualification or use.
# Hash through a checked installed digest program, never the candidate Python.
# Normal commands retain their existing interpreter policy.
_dev_preview_exec_guard() {
  (( ${_DEV_PREVIEW_EXEC_TRUST:-0} )) || return 0
  emulate -L zsh
  setopt EXTENDED_GLOB
  unsetopt force_float
  local executable="${1:-}" REPLY="" before="" after=""
  _dev_preview_exec_snapshot "$executable" || return 1
  before="$REPLY"
  local digest_program="" digest_before="" raw_output="" digest=""
  local -a digest_argv=()
  digest_program=$(whence -p sha256sum 2>/dev/null)
  if [[ -n "$digest_program" ]]; then
    digest_argv=("$digest_program")
  else
    digest_program=$(whence -p shasum 2>/dev/null)
    [[ -n "$digest_program" ]] || return 1
    digest_argv=("$digest_program" -a 256)
  fi
  _dev_preview_exec_snapshot "$digest_program" || return 1
  digest_before="$REPLY"
  local resolved="${executable:A}"
  local -A named_state=() open_state=()
  local -i input_fd=-1 digest_status=1
  zmodload -F zsh/system b:sysopen 2>/dev/null || return 1
  zstat -LH named_state -- "$resolved" 2>/dev/null || return 1
  sysopen -r -o "$_DEV_OPEN_OPTIONS" -u input_fd \
    -- "$resolved" 2>/dev/null || return 1
  {
    zstat -H open_state -f "$(( input_fd ))" 2>/dev/null || return 1
    (( (open_state[mode] & 8#170000) == 8#100000 \
      && open_state[device] == named_state[device] \
      && open_state[inode] == named_state[inode] )) || return 1
    raw_output=$(_dev_run_with_timeout 5 "${digest_argv[@]}" \
      <&$(( input_fd )) 2>/dev/null)
    digest_status=$?
  } always {
    exec {input_fd}<&-
  }
  (( digest_status == 130 || digest_status == 143 )) && return "$digest_status"
  (( digest_status == 0 )) || return 1
  digest="${raw_output%%[[:space:]]*}"
  [[ ${#digest} == 64 && "$digest" != *[^0-9a-f]* ]] || return 1
  _dev_preview_exec_snapshot "$digest_program" || return 1
  [[ "$REPLY" == "$digest_before" ]] || return 1
  _dev_preview_exec_snapshot "$executable" || return 1
  after="$REPLY"
  [[ "$before" == "$after" ]] || return 1
  local identity="${before}${digest}"
  if [[ -n "${_DEV_PREVIEW_EXEC_IDENTITIES[$executable]-}" ]]; then
    [[ "${_DEV_PREVIEW_EXEC_IDENTITIES[$executable]}" == "$identity" ]] \
      || return 1
  else
    _DEV_PREVIEW_EXEC_IDENTITIES[$executable]="$identity"
  fi
  return 0
}

_dev_require_venv() {
  local mode="${1:-}"
  local -i quiet=0
  [[ "$mode" == "quiet" ]] && quiet=1
  if [[ -n "$mode" && "$mode" != "quiet" ]]; then
    _dev_error "Invalid virtual-environment validation mode."
    return 2
  fi

  local project_root="${PWD:A}"
  local venv_directory="${project_root}/.venv"
  local venv_bin="${venv_directory}/bin"
  local project_python="${venv_bin}/python"

  if [[ ! -e "$venv_directory" && ! -L "$venv_directory" ]]; then
    if (( ! quiet )); then
      _dev_error "No .venv found in $PWD."
      _dev_info "Create it with: uv sync"
    fi
    return 1
  fi

  if [[ ! -d "$venv_directory" || -L "$venv_directory" \
    || "${venv_directory:a}" != "${venv_directory:A}" ]]; then
    if (( ! quiet )); then
      _dev_error \
        "Refusing an unsafe project virtual environment: .venv must be a real directory."
      _dev_info "Recreate it in this project with: uv sync"
    fi
    return 1
  fi

  local -i probe_rc=0 unusable_status=0
  local REPLY=""
  if [[ ! -d "$venv_bin" || -L "$venv_bin" \
    || "${venv_bin:A}" != "${venv_directory}/bin" \
    || ! -x "$project_python" ]]; then
    probe_rc=1
  else
    _dev_command_unusable python3 "$project_python" || unusable_status=$?
    (( unusable_status == 0 )) && probe_rc=1
    (( unusable_status > 1 )) && probe_rc=$unusable_status
    (( probe_rc )) || _dev_preview_exec_guard "$project_python" || probe_rc=$?
    (( probe_rc )) || _dev_run_with_timeout 5 "$project_python" -I -c \
      'from pathlib import Path
import sys

expected = Path(sys.argv[1]).resolve()
actual = Path(sys.prefix).resolve()
raise SystemExit(actual != expected or sys.base_prefix == sys.prefix)' \
      "$venv_directory" </dev/null &>/dev/null || probe_rc=$?
  fi
  (( probe_rc == 130 || probe_rc == 143 )) && return "$probe_rc"
  if (( probe_rc )); then
    if (( ! quiet )); then
      _dev_error \
        "The project virtual environment has no usable .venv/bin/python."
      _dev_info "Recreate or synchronize it with: uv sync --all-groups"
    fi
    return 1
  fi
  return 0
}

# --- Host Python for project metadata ----------------------------------------
# The metadata readers need tomllib, which ships with Python 3.11+, but the
# first python3 on PATH is often older: 3.9 from Apple's Command Line Tools or
# 3.10 on Ubuntu 22.04. They therefore share one interpreter, resolved in this
# order: python3, then python3.15 down to python3.11 on PATH, then the
# interpreter that `uv python find --system --no-project '>=3.11'` reports;
# and the validated project .venv interpreter. `--system` keeps uv from
# answering with an unvalidated virtual environment in the working directory.
#
# A candidate qualifies only when `-I -S -c 'import tomllib'` succeeds:
# isolated and without the site module, the import can come only from the
# standard library. Every reader runs the interpreter with the same `-I -S`,
# so the working directory, PYTHONPATH, the user site, and .pth files cannot
# inject code into a parser.
#
# A command run that declares the dynamically scoped _DEV_RUN_PYTHON (the
# dispatcher and the commands that parse repeatedly do) remembers the result,
# including a failure, until it returns. Outside such a run every use resolves
# again, so PATH and installed interpreters stay live in a long-lived shell.

# True when <python> is an executable that imports the standard tomllib.
_dev_python_toml_capable() {
  local python_path="${1:-}"
  [[ "$python_path" == /* && "$python_path" != *[[:cntrl:]]* \
    && -f "$python_path" && -x "$python_path" ]] || return 1
  local REPLY=""
  local -i unusable_status=0
  _dev_command_unusable python3 "$python_path" || unusable_status=$?
  (( unusable_status == 0 )) && return 1
  (( unusable_status == 1 )) || return "$unusable_status"
  _dev_preview_exec_guard "$python_path" || return $?
  _dev_run_with_timeout 5 "$python_path" -I -S -c 'import tomllib' </dev/null &>/dev/null
}

# Each name may occur repeatedly on PATH. Keep the invocation spelling for
# virtual environments, and never split a pathname on an embedded newline.
_dev_python_path_candidates() {
  emulate -L zsh
  local name="$1" directory candidate
  reply=()
  for directory in "${path[@]}"; do
    [[ "$directory" == /* && "$directory" != *[[:cntrl:]]* ]] || continue
    candidate="${directory%/}/$name"
    [[ -f "$candidate" && -x "$candidate" ]] && reply+=("$candidate")
  done
  reply=("${(@u)reply}")
  return 0
}

# The menu asks only whether an installed candidate exists. Actual readers
# also qualify each one, falling through after an incompatible or hung shim.
_dev_python_on_path() {
  emulate -L zsh
  local name candidate
  local -a reply=()
  local -i rc=0
  REPLY=""
  for name in python3 python3.15 python3.14 python3.13 python3.12 python3.11; do
    _dev_python_path_candidates "$name"
    for candidate in "${reply[@]}"; do
      if [[ "${1:-}" == shallow ]]; then
        rc=0
        _dev_command_unusable python3 "$candidate" || rc=$?
        (( rc == 130 || rc == 143 )) && return "$rc"
        (( rc == 0 )) && continue
      else
        rc=0
        _dev_python_toml_capable "$candidate" || rc=$?
        (( rc == 130 || rc == 143 )) && return "$rc"
        (( rc == 0 )) || continue
      fi
      REPLY="$candidate"
      return 0
    done
  done
  REPLY=""
  return 1
}

# REPLY: the absolute interpreter for project metadata readers. Status 1 when
# no candidate provides tomllib; nothing is printed either way.
_dev_python_toml_resolve() {
  emulate -L zsh
  REPLY=""

  local -i remember=${+_DEV_RUN_PYTHON}
  if (( remember )) && [[ -n "$_DEV_RUN_PYTHON" ]]; then
    [[ "$_DEV_RUN_PYTHON" == "!" ]] && return 1
    _dev_preview_exec_guard "$_DEV_RUN_PYTHON" || return $?
    REPLY="$_DEV_RUN_PYTHON"
    return 0
  fi

  local selected="" candidate_path=""
  local -i rc=0
  _dev_python_on_path || rc=$?
  (( rc == 130 || rc == 143 )) && return "$rc"
  (( rc == 0 )) && selected="$REPLY"

  if [[ -z "$selected" ]] && _dev_have_command uv; then
    local -a uv_find=(python find --system --no-project)
    # On a Mac without the Command Line Tools, uv would query the python3
    # placeholder on PATH, which opens Apple's installation dialog, so only
    # uv's own installations are considered in normal execution. Preview
    # instead skips this finder; its literal offline request must not probe
    # the placeholder or acquire an interpreter.
    _dev_path_program uv
    local uv_path="$REPLY"
    local -i can_find=1 placeholder_status=0
    _dev_path_program python3
    _dev_clt_placeholder python3 "$REPLY" || placeholder_status=$?
    (( placeholder_status > 1 )) && return "$placeholder_status"
    if (( ${_DEV_PREVIEW_EXEC_TRUST:-0} )); then
      # Preview may discover an installed interpreter, never download one.
      uv_find+=(--no-python-downloads --offline)
      (( placeholder_status )) || can_find=0
    elif (( ! placeholder_status )); then
      uv_find+=(--python-preference only-managed)
    fi
    rc=1
    if (( can_find )) && [[ "$uv_path" == /* ]]; then
      rc=0
      _dev_preview_exec_guard "$uv_path" || rc=$?
    fi
    if (( rc == 0 )); then
      candidate_path=$(_dev_run_with_timeout 5 "$uv_path" \
        "${uv_find[@]}" '>=3.11' </dev/null 2>/dev/null) || rc=$?
    fi
    (( rc == 0 )) && { _dev_preview_exec_guard "$uv_path" || rc=$? }
    (( rc == 0 )) && { _dev_python_toml_capable "$candidate_path" || rc=$? }
    (( rc == 130 || rc == 143 )) && return "$rc"
    (( rc == 0 )) && selected="$candidate_path"
  fi

  if [[ -z "$selected" ]]; then
    rc=0
    _dev_require_venv quiet || rc=$?
    (( rc == 130 || rc == 143 )) && return "$rc"
    if (( rc == 0 )); then
      candidate_path="${PWD:A}/.venv/bin/python"
      _dev_python_toml_capable "$candidate_path" || rc=$?
      (( rc == 130 || rc == 143 )) && return "$rc"
      (( rc == 0 )) && selected="$candidate_path"
    fi
  fi

  (( remember )) && _DEV_RUN_PYTHON="${selected:-!}"
  [[ -n "$selected" ]] || return 1
  REPLY="$selected"
  return 0
}

# Explains how to provide an interpreter that the resolver finds without
# configuration. The optional argument replaces /etc/os-release for fixtures.
_dev_python_install_hint() {
  local os_release="${1:-/etc/os-release}"

  _dev_info \
    "Detected automatically: python3 or python3.11 through python3.15 on PATH, or a uv-managed Python."
  if _dev_host_is_darwin; then
    _dev_info "Install one with Homebrew: brew install python@3.15"
    _dev_info "Or let uv manage it: uv python install 3.15"
    return 0
  fi

  local release_text="" release_line="" release_value=""
  local -i ubuntu_family=0
  if [[ -f "$os_release" && -r "$os_release" ]]; then
    release_text=$(<"$os_release") 2>/dev/null || release_text=""
  fi
  for release_line in "${(@f)release_text}"; do
    case "$release_line" in
      ID=*|ID_LIKE=*)
        release_value="${${release_line#*=}//[\"\']/}"
        [[ " ${release_value:l} " == *" ubuntu "* ]] && ubuntu_family=1
        ;;
    esac
  done

  _dev_info "Install one with uv: uv python install 3.15"
  if (( ubuntu_family )); then
    _dev_info \
      "Or from the deadsnakes PPA: sudo add-apt-repository ppa:deadsnakes/ppa && sudo apt install python3.15"
  else
    _dev_info "Or install your distribution's Python 3.11+ package."
  fi
}

# Usage: _dev_require_python_toml [purpose]
_dev_require_python_toml() {
  _dev_python_toml_resolve && return 0
  local -i probe_rc=$?
  (( probe_rc == 130 || probe_rc == 143 )) && return "$probe_rc"

  _dev_error \
    "Python 3.11+ with tomllib is required ${1:-to parse pyproject.toml}."
  _dev_python_install_hint
  return 1
}

# Reads one bounded, non-symlinked uv Python request from a pin file
# (.python-version by default) into REPLY. Blank and comment lines are
# ignored, as uv ignores them, and surrounding whitespace, including the CR of
# a CRLF line ending, is trimmed. Multiple or malformed requests are ambiguous
# and fail closed.
_dev_read_python_pin() {
  emulate -L zsh
  setopt LOCAL_OPTIONS EXTENDED_GLOB
  unsetopt multibyte force_float
  local pin_file="${1:-.python-version}"
  REPLY=""

  if [[ -L "$pin_file" || ! -f "$pin_file" || ! -r "$pin_file" ]]; then
    _dev_error "$pin_file must be a readable, non-symlinked regular file."
    return 1
  fi

  zmodload -F zsh/stat b:zstat 2>/dev/null \
    && zmodload -F zsh/system b:sysopen b:sysread 2>/dev/null || {
    _dev_error "The zsh/stat and zsh/system modules are required to inspect $pin_file."
    return 1
  }
  local -A opened=() named=()
  local -i pin_fd=-1
  local pin_content="" field
  sysopen -r -o "$_DEV_OPEN_OPTIONS" -u pin_fd -- "$pin_file" 2>/dev/null || {
    _dev_error "Could not open $pin_file safely."
    return 1
  }
  {
    if ! zstat -H opened -f "$(( pin_fd ))" 2>/dev/null \
      || (( (opened[mode] & 8#170000) != 8#100000 )); then
      _dev_error "Could not inspect $pin_file safely."
      return 1
    fi
    if (( opened[size] > 256 )); then
      _dev_error "Refusing a $pin_file larger than 256 bytes."
      return 1
    fi
    if (( opened[size] )) && ! sysread -s 257 -i "$(( pin_fd ))" pin_content 2>/dev/null; then
      _dev_error "Could not read $pin_file."
      return 1
    fi
    if (( ${#pin_content} != opened[size] )) || [[ "$pin_content" == *$'\0'* ]] \
      || ! zstat -LH named -- "$pin_file" 2>/dev/null; then
      _dev_error "Refusing invalid or changed contents in $pin_file."
      return 1
    fi
    for field in device inode mode uid nlink size mtime ctime; do
      [[ "${opened[$field]}" == "${named[$field]}" ]] || {
        _dev_error "$pin_file changed while it was read."
        return 1
      }
    done
  } always {
    exec {pin_fd}<&-
  }

  local -a pins=()
  local raw_line
  for raw_line in "${(@f)pin_content}"; do
    raw_line="${raw_line##[[:space:]]#}"
    raw_line="${raw_line%%[[:space:]]#}"
    [[ -n "$raw_line" ]] || continue
    # uv ignores comment lines, for example a "# Managed by uv" header.
    [[ "$raw_line" == '#'* ]] && continue
    if [[ "$raw_line" == *[[:space:]]* ]]; then
      _dev_error "$pin_file contains an unsupported whitespace-delimited request."
      return 1
    fi
    pins+=("$raw_line")
  done

  if (( ${#pins[@]} != 1 )); then
    _dev_error "$pin_file must contain exactly one Python request."
    return 1
  fi
  REPLY="${pins[1]}"
  return 0
}

# Runs one find traversal. A directory that only fails with "Permission
# denied" is reported as skipped instead of failing the traversal: nothing
# below it can be listed, so it can be neither discovered nor removed. Any
# other diagnostic keeps the original failing status. The first argument is
# `warn` (name the skipped directory) or `quiet`; the rest goes to find.
_dev_find() {
  emulate -L zsh
  local mode="${1:-quiet}"
  shift
  local -a find_command=(command find)
  if [[ "${1:-}" == --timeout ]]; then
    find_command=(_dev_run_with_timeout "$2" find)
    shift 2
  fi
  local find_errors=""
  local -i find_status=0
  # Results keep flowing to this function's stdout through fd 3 while the
  # C-locale diagnostics are captured, without a temporary file.
  {
    find_errors=$(LC_ALL=C "${find_command[@]}" "$@" 2>&1 1>&3 3>&-) \
      || find_status=$?
  } 3>&1
  (( find_status == 130 || find_status == 143 || find_status == 124 )) && return $find_status
  if (( find_status != 0 )) && [[ -n "$find_errors" ]]; then
    local error_line="" first_unreadable=""
    local -i other_errors=0
    for error_line in "${(@f)find_errors}"; do
      [[ -n "$error_line" ]] || continue
      # The timeout runner freezes an absolute executable. GNU find may
      # include the entire argv[0] in diagnostics, BSD find just the name.
      if [[ "$error_line" == (find|/*/find)': '*': Permission denied' ]]; then
        if [[ -z "$first_unreadable" ]]; then
          first_unreadable="${${error_line#*find: }%: Permission denied}"
          first_unreadable="${${first_unreadable#\'}%\'}"
        fi
      else
        other_errors=1
      fi
    done
    if (( ! other_errors )) && [[ -n "$first_unreadable" ]]; then
      find_status=0
      [[ "$mode" == warn ]] && _dev_warn \
        "Skipping unreadable directory: $(_dev_display_escape "$first_unreadable")"
    fi
  fi
  return $find_status
}

# Copies a bounded NUL-delimited stream without materializing record limit+1.
# The producer receives a closed pipe as soon as the limit is exceeded.
_dev_project_limit_nul_stream() {
  local label="$1"
  local -i limit="$2"
  local record
  local -i count=0

  while IFS= read -r -d '' record; do
    count=$(( count + 1 ))
    if (( count > limit )); then
      _dev_error "$label exceeds the safe limit of $limit entries."
      return 1
    fi
    print -rn -- "$record"$'\0'
  done
  return 0
}

_dev_project_find_path_pattern() {
  local value="$1"
  value="${value//\\/\\\\}"
  value="${value//\*/\\*}"
  value="${value//\?/\\?}"
  value="${value//\[/\\[}"
  REPLY="$value"
}

# Sets reply to one pure find prune group for project-owned state paths.
# Defaults are always excluded at the project root. Valid custom descendants
# are added without creating directories, repairing modes or writing ignores.
_dev_project_state_exclusion() {
  reply=()
  if (( ! ${+functions[_dev_state_resolve]} \
    || ! ${+functions[_dev_directory_identity]} )); then
    _dev_error "State path validation is unavailable for project discovery."
    return 2
  fi

  local project_prefix="${${PWD:A}%/}/"
  local configured state_path REPLY=""
  local -a state_paths=('./.dev-suite-backups' './dev-suite-reports')
  for configured in "$DEV_BACKUP_DIR" "$DEV_REPORT_DIR"; do
    [[ -n "$configured" && "/$configured/" != */../* ]] || continue
    # Read-only discovery excludes the physical location too. State writers
    # still require the original configuration to contain no symlink.
    state_path="${configured:A}"
    _dev_state_resolve "$state_path" "project state" >/dev/null 2>&1 \
      || continue
    [[ "$state_path" == "$project_prefix"* ]] || continue
    if [[ -e "$state_path" || -L "$state_path" ]]; then
      _dev_directory_identity "$state_path" "project state directory" \
        >/dev/null 2>&1 || continue
    fi
    state_paths+=("./${state_path#"$project_prefix"}")
  done

  local -a path_expression=()
  for state_path in "${state_paths[@]}"; do
    _dev_project_find_path_pattern "$state_path"
    path_expression+=(-path "$REPLY" -o)
  done
  path_expression[-1]=()
  reply=(\( -type d \( "${path_expression[@]}" \) -prune \))
  return 0
}

# Sets `reply` to a bounded set of nested repository roots. Generated and bare
# repository trees are pruned before marker discovery. Status 2 means the
# inventory could not be trusted.
_dev_project_repository_roots() {
  local maximum_records="$1"
  local depth="${2:-$_DEV_PROJECT_CONTENT_DEPTH}"
  reply=()

  _dev_validate_scan_depth || return 2
  _dev_validate_bounded_integer \
    "project repository limit" "$maximum_records" 1 10000 || return 2
  local -i limit=$(( 10#$maximum_records ))
  _dev_project_state_exclusion || return 2
  local -a state_exclusion=("${reply[@]}")
  reply=()

  local repository_markers=""
  repository_markers=$(
    _dev_pipe_producer _dev_find warn . \
      -mindepth 1 \
      -maxdepth "$depth" \
      \( -type d \( \
        -name '.venv' -o -name 'node_modules' \
        -o -name 'vendor' -o -name 'vendored' \
        -o -name 'build' -o -name 'dist' \
        -o -name 'site-packages' -o -name 'dist-packages' \
        -o -name '.tox' -o -name '.nox' \
        -o -name '?*.git' \
      \) -prune \) -o \
      \( -name '.git' -print0 -prune \) -o \
      "${state_exclusion[@]}" \
      | _dev_project_limit_nul_stream \
        "Nested repository marker inventory" "$limit"
    local -a pipeline_status=("${pipestatus[@]}")
    (( ${pipeline_status[(Ie)194]} )) && return 130
    (( ${pipeline_status[(Ie)143]} )) && return 143
    (( pipeline_status[1] == 0 && pipeline_status[2] == 0 ))
  ) || {
    local -i scan_status=$?
    (( scan_status == 130 || scan_status == 143 )) && return "$scan_status"
    _dev_error "Could not discover nested repository boundaries."
    return 2
  }

  local -A seen=()
  local marker repository_root
  for marker in ${(0)repository_markers}; do
    [[ -n "$marker" ]] || continue
    repository_root="${marker:h}"
    [[ "$repository_root" != "." ]] || continue
    (( ${+seen[$repository_root]} )) && continue
    seen[$repository_root]=1
    reply+=("$repository_root")
  done
  return 0
}

# Sets `reply` to the find exclusion expression shared by project probes and
# inventories. Nested repository paths are treated as literal find patterns.
_dev_project_exclusions() {
  local REPLY
  local -a repository_roots=("$@")
  _dev_project_state_exclusion || return 2
  local -a state_exclusion=("${reply[@]}")
  reply=(
    \( -type d \( \
      -name '.git' -o -name '*.git' \
      -o -name '.venv' -o -name 'node_modules' \
      -o -name 'vendor' -o -name 'vendored' \
      -o -name 'build' -o -name 'dist' \
      -o -name 'site-packages' -o -name 'dist-packages' \
      -o -name '.tox' -o -name '.nox' \
    \) -prune \) -o
  )

  reply+=("${state_exclusion[@]}" -o)
  local repository_root
  for repository_root in "${repository_roots[@]}"; do
    _dev_project_find_path_pattern "$repository_root"
    reply+=(\( -path "$REPLY" -prune \) -o)
  done
  return 0
}

# Bounded project probe. Status 0 means a match, 1 means no match, 2 means
# discovery failed, and 130 or 143 that it was interrupted. Callers must not
# turn an I/O error into a clean no-op.
_dev_project_has_files() {
  _dev_project_has_files_within "$_DEV_PROJECT_CONTENT_DEPTH" "$@"
}

# The same probe bounded by DEV_SCAN_DEPTH, for the advisory stack summary.
_dev_project_has_stack_files() {
  _dev_validate_scan_depth || return 2
  _dev_project_has_files_within "$DEV_SCAN_DEPTH" "$@"
}

_dev_project_has_files_within() {
  local depth="${1:-}"
  shift
  _dev_validate_scan_depth || return 2
  (( $# > 0 )) || {
    _dev_error "At least one project filename pattern is required."
    return 2
  }

  local -a name_expression=()
  local pattern
  for pattern in "$@"; do
    [[ -n "$pattern" ]] || {
      _dev_error "Project filename patterns must not be empty."
      return 2
    }
    name_expression+=(-name "$pattern" -o)
  done
  name_expression[-1]=()

  local -a reply=()
  local -i scan_status=0
  _dev_project_repository_roots 512 "$depth" || scan_status=$?
  (( scan_status == 130 || scan_status == 143 )) && return "$scan_status"
  (( scan_status )) && return 2
  local -a repository_roots=("${reply[@]}")
  _dev_project_exclusions "${repository_roots[@]}" || return 2
  local -a exclusions=("${reply[@]}")

  local found=""
  found=$(_dev_find quiet . -maxdepth "$depth" \
    "${exclusions[@]}" \
    -type f \( "${name_expression[@]}" \) \
    -print -quit)
  local -i find_status=$?
  (( find_status == 130 || find_status == 143 )) && return "$find_status"
  if (( find_status != 0 )); then
    _dev_error "Could not probe project files."
    return 2
  fi
  [[ -n "$found" ]]
}

# Sets `reply` to a bounded, NUL-safe inventory of project files matching any
# supplied name pattern. Generated trees and nested repositories are pruned
# before traversal so the returned scope matches the suite's project probes.
_dev_project_files() {
  local maximum_records="$1"
  shift
  reply=()

  _dev_validate_scan_depth || return 1
  _dev_validate_bounded_integer \
    "project file limit" "$maximum_records" 1 10000 || return 1
  (( $# > 0 )) || {
    _dev_error "At least one project filename pattern is required."
    return 2
  }

  local -a name_expression=()
  local pattern
  for pattern in "$@"; do
    [[ -n "$pattern" ]] || {
      _dev_error "Project filename patterns must not be empty."
      return 2
    }
    name_expression+=(-name "$pattern" -o)
  done
  name_expression[-1]=()

  local -i scan_status=0
  _dev_project_repository_roots "$maximum_records" || scan_status=$?
  (( scan_status == 130 || scan_status == 143 )) && return "$scan_status"
  (( scan_status )) && return 1
  local -a repository_roots=("${reply[@]}")
  _dev_project_exclusions "${repository_roots[@]}" || return 1
  local -a exclusions=("${reply[@]}")

  local -i limit=$(( 10#$maximum_records ))
  local discovered=""
  discovered=$(
    _dev_pipe_producer _dev_find quiet . \
      -maxdepth "$_DEV_PROJECT_CONTENT_DEPTH" \
      "${exclusions[@]}" \
      -type f \( "${name_expression[@]}" \) -print0 \
      | _dev_project_limit_nul_stream "Project file inventory" "$limit"
    local -a pipeline_status=("${pipestatus[@]}")
    (( ${pipeline_status[(Ie)194]} )) && return 130
    (( ${pipeline_status[(Ie)143]} )) && return 143
    (( pipeline_status[1] == 0 && pipeline_status[2] == 0 ))
  ) || {
    scan_status=$?
    (( scan_status == 130 || scan_status == 143 )) && return "$scan_status"
    _dev_error "Could not enumerate project files."
    return 1
  }
  reply=(${(0)discovered})
  return 0
}

# Parses declared dependencies as TOML and compares normalized distribution
# names. This prevents comments and unrelated strings from manufacturing a
# project tool match while still accepting every PEP 503 spelling variant.
#
# Status: 0 when declared, 1 when absent, and 2 when metadata cannot be parsed
# safely. Interruptions retain status 130 or 143. The optional `quiet` mode
# is reserved for advisory menu annotations.
_dev_pyproject_has_dep() {
  local name="$1"
  local mode="${2:-}"
  local -i quiet=0
  [[ "$mode" == "quiet" ]] && quiet=1
  [[ -e "pyproject.toml" || -L "pyproject.toml" ]] || return 1

  if [[ -z "$name" || ( -n "$mode" && "$mode" != "quiet" ) ]]; then
    (( quiet )) || _dev_error "A valid dependency name is required."
    return 2
  fi

  local REPLY=""
  local -i probe_status=0
  if (( quiet )); then
    _dev_python_toml_resolve || probe_status=$?
  else
    _dev_require_python_toml || probe_status=$?
  fi
  (( probe_status == 130 || probe_status == 143 )) && return "$probe_status"
  (( probe_status == 0 )) || return 2
  local metadata_python="$REPLY"

  command "$metadata_python" -I -S -c '
import os
import re
import stat
import sys
import tomllib

MAX_PYPROJECT_SIZE = 2 * 1024 * 1024
name_pattern = re.compile(
    r"^[A-Za-z0-9](?:[A-Za-z0-9._-]*[A-Za-z0-9])?$"
)
dependency_pattern = re.compile(
    r"^\s*"
    r"([A-Za-z0-9](?:[A-Za-z0-9._-]*[A-Za-z0-9])?)"
    r"(?=\s*(?:\[|\(|@|[<>=!~;]|$))"
)


def normalize(value):
    if not isinstance(value, str) or not name_pattern.fullmatch(value):
        return None
    return re.sub(r"[-_.]+", "-", value).lower()


requested = normalize(sys.argv[1])
if requested is None:
    raise SystemExit(2)

try:
    path = "pyproject.toml"
    flags = os.O_RDONLY
    flags |= getattr(os, "O_CLOEXEC", 0)
    flags |= getattr(os, "O_NOFOLLOW", 0)
    flags |= getattr(os, "O_NONBLOCK", 0)

    path_before = os.lstat(path)
    descriptor = os.open(path, flags)
    try:
        before = os.fstat(descriptor)
        if not stat.S_ISREG(path_before.st_mode) \
                or not stat.S_ISREG(before.st_mode) \
                or (path_before.st_dev, path_before.st_ino) != (
                    before.st_dev,
                    before.st_ino,
                ):
            raise ValueError
        if before.st_size > MAX_PYPROJECT_SIZE:
            raise SystemExit(4)

        chunks = []
        length = 0
        while length <= MAX_PYPROJECT_SIZE:
            chunk = os.read(
                descriptor,
                min(1024 * 1024, MAX_PYPROJECT_SIZE + 1 - length),
            )
            if not chunk:
                break
            chunks.append(chunk)
            length += len(chunk)

        after = os.fstat(descriptor)
        path_after = os.lstat(path)
        stable_before = (
            before.st_dev,
            before.st_ino,
            before.st_size,
            before.st_mtime_ns,
            before.st_ctime_ns,
            before.st_mode,
        )
        stable_after = (
            after.st_dev,
            after.st_ino,
            after.st_size,
            after.st_mtime_ns,
            after.st_ctime_ns,
            after.st_mode,
        )
        if length > MAX_PYPROJECT_SIZE:
            raise SystemExit(4)
        if stable_before != stable_after \
                or (path_after.st_dev, path_after.st_ino) != (
                    after.st_dev,
                    after.st_ino,
                ):
            raise ValueError
    finally:
        os.close(descriptor)

    data = tomllib.loads(b"".join(chunks).decode("utf-8"))
except (
        OSError,
        UnicodeError,
        ValueError,
        tomllib.TOMLDecodeError,
):
    raise SystemExit(2)

declared = []
project = data.get("project", {})
if not isinstance(project, dict):
    raise SystemExit(2)

dependencies = project.get("dependencies", [])
if not isinstance(dependencies, list) \
  or any(not isinstance(value, str) for value in dependencies):
    raise SystemExit(2)
declared.extend(dependencies)

optional = project.get("optional-dependencies", {})
if not isinstance(optional, dict):
    raise SystemExit(2)
for dependencies in optional.values():
    if not isinstance(dependencies, list) \
      or any(not isinstance(value, str) for value in dependencies):
        raise SystemExit(2)
    declared.extend(dependencies)

groups = data.get("dependency-groups", {})
if not isinstance(groups, dict):
    raise SystemExit(2)
for dependencies in groups.values():
    if not isinstance(dependencies, list):
        raise SystemExit(2)
    for dependency in dependencies:
        if isinstance(dependency, str):
            declared.append(dependency)
        elif not (
            isinstance(dependency, dict)
            and set(dependency) == {"include-group"}
            and isinstance(dependency["include-group"], str)
        ):
            raise SystemExit(2)

for dependency in declared:
    if not isinstance(dependency, str):
        continue
    match = dependency_pattern.match(dependency)
    if match is not None and normalize(match.group(1)) == requested:
        raise SystemExit(0)

raise SystemExit(3)
' "$name" 2>/dev/null
  local -i parser_status=$?
  case "$parser_status" in
    0) return 0 ;;
    3) return 1 ;;
    130|143) return "$parser_status" ;;
    4)
      (( quiet )) \
        || _dev_error "Refusing to parse a pyproject.toml larger than 2 MiB."
      return 2
      ;;
    *)
      (( quiet )) \
        || _dev_error "Could not parse dependency metadata in pyproject.toml."
      return 2
      ;;
  esac
}

# --- Remote-code policy -----------------------------------------------------

# uvx/npx fetch and execute the newest published package. Callers use this to
# decide whether an ephemeral runner is permitted for this shell session.
_dev_ephemeral_allowed() {
  _dev_validate_allow_ephemeral || return 2
  [[ "$DEV_ALLOW_EPHEMERAL" == "1" ]]
}

_dev_refuse_ephemeral() {
  local tool_name="$1"
  local install_hint="${2:-}"

  _dev_error \
    "$tool_name is not installed locally and ephemeral execution is disabled."
  _dev_info \
    "Ephemeral runners (uvx/npx) download and execute unverified remote code."
  [[ -n "$install_hint" ]] && _dev_info "Install it locally: $install_hint"
  _dev_info \
    "To allow ephemeral runners for this session: export DEV_ALLOW_EPHEMERAL=1"
  return 1
}

# TLS does not establish artifact integrity. This suite never pipes a remote
# installer into a shell; it prints the officially documented procedure.
_dev_refuse_remote_installer() {
  local tool_name="$1"
  shift

  _dev_error \
    "Refusing to pipe an unverified remote installer for $tool_name to a shell."
  _dev_info "Use a verified installation path instead:"
  local line
  for line in "$@"; do
    _dev_dim "$line"
  done
  return 1
}

# --- Tool runner resolution -------------------------------------------------
# Every quality gate resolves its backend through one of these helpers so the
# fallback order, and the point at which remote code would be executed, is
# identical across the suite.

# Sets `reply` to an exact project-environment executable or isolated Python
# module runner. The executable's resolved object must remain below .venv;
# .venv/bin/python itself may be the normal interpreter symlink created by a
# virtual environment.
#
# The fourth argument describes why the tool is required and controls only the
# diagnostic wording: declared, configured, or required. The optional fifth
# argument is `quiet`, reserved for advisory menu probes.
_dev_exact_project_python_tool_runner() {
  setopt LOCAL_OPTIONS EXTENDED_GLOB

  local tool_name="${1:-}"
  local module_name="${2:-}"
  local install_hint="${3:-uv add --dev $tool_name}"
  local requirement="${4:-required}"
  local mode="${5:-}"
  local -i quiet=0
  [[ "$mode" == "quiet" ]] && quiet=1
  reply=()

  if [[ -z "$tool_name" || -z "$module_name" \
    || "$tool_name" != [a-zA-Z0-9][a-zA-Z0-9_.-]# \
    || "$module_name" != [a-zA-Z_][a-zA-Z0-9_.]# \
    || "$requirement" != (declared|configured|required) \
    || ( -n "$mode" && "$mode" != "quiet" ) ]]; then
    (( quiet )) \
      || _dev_error "A valid project Python tool and module are required."
    return 2
  fi

  if (( quiet )); then
    _dev_require_venv quiet || return $?
  else
    _dev_require_venv || return $?
  fi

  local project_root="${PWD:A}"
  local venv_directory="${project_root}/.venv"
  local tool_executable="${venv_directory}/bin/${tool_name}"
  local resolved_executable=""
  local project_python="${venv_directory}/bin/python"

  # Prefer an isolated module runner when the module has an executable
  # __main__. This avoids trusting a project wrapper whose shebang might
  # resolve python through PATH. Native tools and packages without __main__
  # fall back to their exact in-environment executable below.
  _dev_preview_exec_guard "$project_python" || return $?
  local -i probe_status=0
  if _dev_run_with_timeout 5 "$project_python" -I -c \
    'from pathlib import Path
import importlib.util
import sys

name = sys.argv[1]
environment = Path(sys.argv[2]).resolve()
spec = importlib.util.find_spec(name)
if spec is None:
    raise SystemExit(1)


def inside_environment(candidate):
    try:
        Path(candidate).resolve().relative_to(environment)
        return True
    except (OSError, RuntimeError, ValueError):
        return False


if spec.submodule_search_locations is None:
    raise SystemExit(
        spec.origin is None or not inside_environment(spec.origin)
    )
for location in spec.submodule_search_locations:
    main_file = Path(location, "__main__.py")
    if main_file.is_file() and inside_environment(main_file):
        raise SystemExit(0)
raise SystemExit(1)' \
    "$module_name" "$venv_directory" &>/dev/null; then
    (( quiet )) \
      || _dev_info \
        "Using $module_name from the isolated project virtual environment."
    reply=("$project_python" -I -m "$module_name")
    return 0
  else
    probe_status=$?
    (( probe_status == 130 || probe_status == 143 )) && return "$probe_status"
  fi

  # A project executable gets the same WSL check as one found on PATH.
  local REPLY=""
  if [[ -f "$tool_executable" && -x "$tool_executable" ]] \
    && _dev_command_unusable "$tool_name" "$tool_executable"; then
    (( quiet )) \
      || _dev_warn ".venv/bin/$tool_name is a Windows program and was not used."
  elif [[ -f "$tool_executable" && -x "$tool_executable" ]]; then
    resolved_executable="${tool_executable:A}"
    if [[ -f "$resolved_executable" && -x "$resolved_executable" \
      && "$resolved_executable" == "${venv_directory}/"* ]] \
      && _dev_preview_exec_guard "$project_python" \
      && _dev_preview_exec_guard "$resolved_executable" \
      && _dev_run_with_timeout 5 "$project_python" -I -c \
        'import os
import stat
import sys

flags = os.O_RDONLY | getattr(os, "O_CLOEXEC", 0)
flags |= getattr(os, "O_NOFOLLOW", 0)
flags |= getattr(os, "O_NONBLOCK", 0)
descriptor = os.open(sys.argv[1], flags)
try:
    before = os.fstat(descriptor)
    if not stat.S_ISREG(before.st_mode):
        raise SystemExit(1)
    header = os.read(descriptor, 4096)
    after = os.fstat(descriptor)
    linked = os.lstat(sys.argv[1])
    if (
        (before.st_dev, before.st_ino, before.st_size, before.st_mtime_ns)
        != (after.st_dev, after.st_ino, after.st_size, after.st_mtime_ns)
        or (linked.st_dev, linked.st_ino) != (after.st_dev, after.st_ino)
    ):
        raise SystemExit(1)
finally:
    os.close(descriptor)

if not header.startswith(b"#!"):
    raise SystemExit(0)
first_line, separator, _ = header.partition(b"\n")
if not separator:
    raise SystemExit(1)
expected = ("#!" + sys.argv[2]).encode()
raise SystemExit(
    first_line != expected and not first_line.startswith(expected + b" ")
)' "$resolved_executable" "$project_python" &>/dev/null; then
      _dev_preview_exec_guard "$resolved_executable" || return $?
      (( quiet )) \
        || _dev_info "Using the exact project executable: .venv/bin/$tool_name"
      reply=("$resolved_executable")
      return 0
    else
      probe_status=$?
      (( probe_status == 130 || probe_status == 143 )) && return "$probe_status"
    fi
  fi

  if (( ! quiet )); then
    case "$requirement" in
      declared)
        _dev_error \
          "$tool_name is declared but is not installed in the project virtual environment."
        ;;
      configured)
        _dev_error \
          "$tool_name is configured but is not installed in the project virtual environment."
        ;;
      *)
        _dev_error \
          "$tool_name is required but is not installed in the project virtual environment."
        ;;
    esac
    _dev_info "Synchronize the project environment first: uv sync --all-groups"
    [[ -n "$install_hint" ]] && _dev_info "If it is undeclared, add it with: $install_hint"
  fi
  return 1
}

# Tests whether one module is importable only through the validated project
# interpreter. This never consults PATH, the current directory, PYTHONPATH, or
# the user site. The optional `quiet` mode is for advisory probes.
_dev_project_python_module_available() {
  setopt LOCAL_OPTIONS EXTENDED_GLOB

  local module_name="${1:-}"
  local mode="${2:-}"
  local -i quiet=0
  [[ "$mode" == "quiet" ]] && quiet=1

  if [[ -z "$module_name" \
    || "$module_name" != [a-zA-Z_][a-zA-Z0-9_.]# \
    || ( -n "$mode" && "$mode" != "quiet" ) ]]; then
    (( quiet )) || _dev_error "A valid Python module name is required."
    return 2
  fi

  if (( quiet )); then
    _dev_require_venv quiet || return $?
  else
    _dev_require_venv || return $?
  fi

  local project_python="${PWD:A}/.venv/bin/python"
  _dev_run_with_timeout 5 "$project_python" -I -c \
    'from pathlib import Path
import importlib.util
import sys

environment = Path(sys.argv[2]).resolve()
spec = importlib.util.find_spec(sys.argv[1])
if spec is None:
    raise SystemExit(1)
candidates = []
if spec.origin is not None:
    candidates.append(spec.origin)
if spec.submodule_search_locations is not None:
    candidates.extend(spec.submodule_search_locations)
for candidate in candidates:
    try:
        Path(candidate).resolve().relative_to(environment)
        raise SystemExit(0)
    except (OSError, RuntimeError, ValueError):
        continue
raise SystemExit(1)' "$module_name" "${PWD:A}/.venv" &>/dev/null
}

# Sets `reply` to the command prefix for a Python tool.
# Order for a declared dependency: exact project environment only. An
# undeclared tool may use a PATH binary, then the explicitly enabled uvx
# fallback. This prevents uv from finding a global executable for a
# declared-but-unsynchronized dependency.
_dev_python_tool_runner() {
  local tool_name="$1"
  local install_hint="${2:-uv add --dev $tool_name}"
  local module_name="${3:-${tool_name//-/_}}"
  reply=()

  _dev_validate_allow_ephemeral || return 1

  local -i dependency_status=0
  _dev_pyproject_has_dep "$tool_name" || dependency_status=$?
  (( dependency_status == 130 || dependency_status == 143 )) && return "$dependency_status"
  (( dependency_status == 2 )) && return 1

  if (( dependency_status == 0 )); then
    _dev_exact_project_python_tool_runner \
      "$tool_name" "$module_name" "$install_hint" declared
    return $?
  fi

  local REPLY=""
  if _dev_external_command "$tool_name"; then
    _dev_info "Using the installed $tool_name binary."
    reply=("$REPLY")
    return 0
  fi
  _dev_command_unusable_hint "$tool_name"

  if _dev_ephemeral_allowed; then
    if _dev_external_command uvx; then
      _dev_warn "Running $tool_name through uvx: this downloads remote code."
      reply=("$REPLY" "$tool_name")
      return 0
    fi

    _dev_error \
      "$tool_name is not installed locally and the uvx runner was not found."
    [[ -n "$install_hint" ]] && _dev_info "Install it locally: $install_hint"
    return 1
  fi

  _dev_refuse_ephemeral "$tool_name" "$install_hint"
}

# Sets `reply` to an installed-environment inventory command. Unlike quality
# gates, inventory tools must inspect this project's environment and therefore
# may never fall back to an arbitrary global binary or an overlay environment.
# The module must already be installed in this project's .venv; adding the
# inventory tool ephemerally would contaminate the inventory being measured.
_dev_project_python_tool_runner() {
  setopt LOCAL_OPTIONS EXTENDED_GLOB

  local tool_name="${1:-}"
  local module_name="${2:-}"
  local install_hint="${3:-uv add --dev $tool_name}"
  reply=()

  if [[ -z "$tool_name" || -z "$module_name" \
    || "$tool_name" != [a-zA-Z0-9][a-zA-Z0-9_.-]# \
    || "$module_name" != [a-zA-Z_][a-zA-Z0-9_.]# ]]; then
    _dev_error "A valid tool and Python module are required."
    return 2
  fi

  _dev_require_venv || return $?

  local project_python="${PWD:A}/.venv/bin/python"
  if _dev_run_with_timeout 5 "$project_python" -I -c \
      'from pathlib import Path
import importlib.util
import sys

environment = Path(sys.argv[2]).resolve()
spec = importlib.util.find_spec(sys.argv[1])
if spec is None:
    raise SystemExit(1)
candidates = []
if spec.origin is not None:
    candidates.append(spec.origin)
if spec.submodule_search_locations is not None:
    candidates.extend(spec.submodule_search_locations)
for candidate in candidates:
    try:
        Path(candidate).resolve().relative_to(environment)
        raise SystemExit(0)
    except (OSError, RuntimeError, ValueError):
        continue
raise SystemExit(1)' "$module_name" "${PWD:A}/.venv" &>/dev/null; then
    _dev_info "Using $module_name from the isolated project virtual environment."
    reply=("$project_python" -I -m "$module_name")
    return 0
  else
    local -i probe_status=$?
    (( probe_status == 130 || probe_status == 143 )) && return "$probe_status"
  fi

  local -i dependency_status=0
  _dev_pyproject_has_dep "$tool_name" || dependency_status=$?
  (( dependency_status == 130 || dependency_status == 143 )) && return "$dependency_status"
  (( dependency_status == 2 )) && return 1

  if (( dependency_status == 0 )); then
    _dev_error \
      "$tool_name is declared but is not importable from the project virtual environment."
    _dev_info "Synchronize the declared environment first: uv sync --all-groups"
  else
    _dev_error \
      "$tool_name is not installed in the project virtual environment."
    _dev_info "Install it into the project environment: $install_hint"
  fi
  _dev_info \
    "Ephemeral runners are disabled for installed-environment inventories."
  return 1
}

# Sets `reply` to the command prefix for a Node tool.
# Order: project node_modules -> local binary -> ephemeral npx.
# Selecting node_modules avoids the npx fallback, but the project-controlled
# executable can still run code or perform its own network and file effects.
_dev_node_tool_runner() {
  local tool_name="$1"
  local package_name="${2:-$tool_name}"
  reply=()

  _dev_validate_allow_ephemeral || return 1

  local REPLY=""
  local project_bin="${PWD:A}/node_modules/.bin/${tool_name}"
  if [[ -f "$project_bin" && -x "$project_bin" ]]; then
    # A project launcher gets the same WSL check as one found on PATH.
    if _dev_command_unusable "$tool_name" "$project_bin"; then
      _dev_warn \
        "node_modules/.bin/$tool_name is a Windows program and was not used."
    else
      _dev_info "Using the project dependency (node_modules/.bin/$tool_name)."
      reply=("$project_bin")
      return 0
    fi
  fi

  if _dev_external_command "$tool_name"; then
    _dev_info "Using the installed $tool_name binary."
    reply=("$REPLY")
    return 0
  fi
  _dev_command_unusable_hint "$tool_name"

  if _dev_external_command npx && _dev_ephemeral_allowed; then
    local npx_path="$REPLY"
    _dev_warn "Running $package_name through npx: this downloads remote code."
    reply=("$npx_path" --yes "$package_name")
    return 0
  fi

  _dev_refuse_ephemeral "$tool_name" "npm install --save-dev $package_name"
}

# >>> zdx-primitive owner-only-write
# Private: true when only its owner and root can write an object with this
# owner, group and mode. Group write access passes only on an object of the
# current user, and only for a group that lets no other account in:
# - Linux: the current user is its only member. Debian, Ubuntu and Fedora give
#   every user such a group and the umask 002, so new files are group-writable.
#   /etc/passwd and /etc/group must name both, which excludes network accounts.
# - macOS: admin (80), the group of Homebrew's directories. Its members can
#   already become root.
# Access control lists are not read. Usage: _dev_owner_only_write UID GID MODE
_dev_owner_only_write() {
  emulate -L zsh
  setopt extended_glob
  local uid="${1-}" gid="${2-}" mode="${3-}"
  [[ "$uid" == <-> && "$gid" == <-> && "$mode" == <-> ]] || return 1
  (( (mode & 8#22) != 0 )) || return 0
  (( (mode & 8#22) == 8#20 && uid == EUID && EUID != 0 )) || return 1
  case "${OSTYPE:-}" in
    darwin*) (( gid == 80 )); return ;;
    linux*) ;;
    *) return 1 ;;
  esac
  [[ -r /etc/passwd && -r /etc/group ]] || return 1
  local -a accounts=(${(f)"$(</etc/passwd)"}) entries=() names=() members=()
  local -a malformed=()
  names=(${(M)accounts:#[^:]#:[^:]#:${EUID}(|:*)})
  members=(${(M)accounts:#[^:]#:[^:]#:[^:]#:${gid}(|:*)})
  entries=(${(M)${(f)"$(</etc/group)"}:#[^:]#:[^:]#:${gid}(|:*)})
  # A record that lacks its name or a field, or has one too many, proves nothing.
  accounts=($names $members)
  malformed=(${accounts:#[^:]##(:[^:]#)(#c6)} ${entries:#[^:]##(:[^:]#)(#c3)})
  (( ${#names} && ${#entries} && ! ${#malformed} )) || return 1
  # Its members are the accounts that have it as primary group and those listed.
  names=(${names%%:*})
  members=(${members%%:*} ${(s:,:)${(j:,:)entries##*:}})
  (( ${#members} )) || return 1
  members=(${members:|names})
  (( ${#members} == 0 ))
}
# <<< zdx-primitive owner-only-write

# Rechecks the canonical temporary root's ancestors without changing the
# shared trusted-alias resolver. Writable parents must be root-owned sticky
# directories; other parents must be owned by root or the current user.
_dev_temp_ancestors_trusted() {
  emulate -L zsh
  local temp_root="${1-}" ancestor
  [[ -n "$temp_root" && "$temp_root" == /* \
    && "$temp_root" == "${temp_root:A}" ]] || return 1
  zmodload -F zsh/stat b:zstat 2>/dev/null || return 1
  local -A root_metadata=() ancestor_metadata=()
  zstat -LH root_metadata -- / 2>/dev/null || return 1
  [[ "${root_metadata[uid]-}" == <-> ]] || return 1
  ancestor="${temp_root:h}"
  while true; do
    ancestor_metadata=()
    [[ -d "$ancestor" && ! -L "$ancestor" ]] \
      && zstat -LH ancestor_metadata -- "$ancestor" 2>/dev/null \
      || return 1
    [[ "${ancestor_metadata[uid]-}" == <-> \
      && "${ancestor_metadata[mode]-}" == <-> ]] || return 1
    if (( ancestor_metadata[uid] != EUID \
      && ancestor_metadata[uid] != root_metadata[uid] )); then
      _dev_error "A temporary-root ancestor has an untrusted owner: ${(V)ancestor}"
      return 1
    fi
    if (( ancestor_metadata[uid] != root_metadata[uid] \
      || (ancestor_metadata[mode] & 8#1000) == 0 )) \
      && ! _dev_owner_only_write "${ancestor_metadata[uid]}" \
        "${ancestor_metadata[gid]}" "${ancestor_metadata[mode]}"; then
      _dev_error "A temporary-root ancestor is writable by others: ${(V)ancestor}"
      return 1
    fi
    [[ "$ancestor" == / ]] && break
    ancestor="${ancestor:h}"
  done
}

# stdout: device:inode:mode:uid for an update workspace or PyPI cache root.
# A sticky bit does not make a user-owned shared directory private.
_dev_temp_root_identity() {
  emulate -L zsh
  local temp_root="$1"
  local literal="${temp_root:a}"
  if [[ "$literal" != "${temp_root:A}" || ! -d "$literal" || -L "$literal" \
    || ! -w "$literal" ]]; then
    _dev_error "TMPDIR must name a writable directory without untrusted symbolic links."
    return 1
  fi
  _dev_temp_ancestors_trusted "$literal" || return 1

  local -A metadata=()
  if ! zstat -LH metadata -- "$literal" 2>/dev/null \
    || (( (metadata[mode] & 8#170000) != 8#040000 )); then
    _dev_error "Could not inspect TMPDIR: ${(V)literal}"
    return 1
  fi
  if (( metadata[uid] == EUID )) \
    && _dev_owner_only_write "${metadata[uid]}" "${metadata[gid]}" \
      "${metadata[mode]}"; then
    :
  elif (( metadata[uid] == 0 && (metadata[mode] & 8#1000) != 0 \
    && (metadata[mode] & 8#2) != 0 )); then
    :
  else
    _dev_error \
      "TMPDIR must be writable only by the current user, or root-owned with the sticky bit and writable by everyone."
    return 1
  fi

  print -r -- \
    "${metadata[device]}:${metadata[inode]}:${metadata[mode]}:${metadata[uid]}"
}

# --- Spinner ----------------------------------------------------------------
# Inline progress indicator for bounded, long-running network work.

typeset -g _DEV_SPINNER_PID=""

_dev_spinner_unicode() {
  if (( ${+functions[_zdx_unicode_enabled]} )); then
    _zdx_unicode_enabled
    return $?
  fi
  local locale_name="${LC_ALL:-${LC_CTYPE:-${LANG:-}}}"
  [[ "${locale_name:l}" == *utf(-|)8* ]]
}

_dev_spinner_start() {
  emulate -L zsh
  unsetopt monitor

  # A spinner is UI. Without a terminal on stderr it would corrupt captured
  # output, so it degrades to a single status line.
  if ! _dev_color_enabled; then
    _dev_info "${1:-Working}..."
    return 0
  fi

  local message="${1:-Working}"
  (
    local -a frames=('|' '/' '-' '\')
    _dev_spinner_unicode && frames=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)
    local -i index=1
    while true; do
      printf '\r\033[0;36m  %s %s...\033[0m' \
        "$frames[index]" "$message" >&2
      index=$(( index % ${#frames} + 1 ))
      command sleep 0.1 || break
    done
  ) &
  _DEV_SPINNER_PID=$!
}

_dev_spinner_stop() {
  setopt LOCAL_OPTIONS NO_MONITOR
  [[ -n "$_DEV_SPINNER_PID" ]] || return 0

  builtin kill "$_DEV_SPINNER_PID" 2>/dev/null
  wait "$_DEV_SPINNER_PID" 2>/dev/null
  _DEV_SPINNER_PID=""
  _dev_color_enabled && printf '\r\033[K' >&2
  return 0
}

# --- Path boundary safety ---------------------------------------------------

# Resolves the directory a recursive cleanup may traverse. Protected roots are
# refused before any target is calculated.
_dev_scan_root() {
  local root="${PWD:A}"

  if [[ -z "$root" || "$root" == "/" ]]; then
    _dev_error "Refusing to run a recursive cleanup at the filesystem root."
    return 1
  fi

  if [[ "$root" == "${HOME:A}" || "${HOME:A}" == "$root"/* ]]; then
    _dev_error \
      "Refusing to run a recursive cleanup in the home directory or one of its ancestors."
    _dev_info "Change into a project directory first."
    return 1
  fi

  # The installed suite tree is deliberately NOT protected here. It holds no
  # data these patterns match, and refusing it would stop the ZDX repository
  # from using its own tooling. The real hazards are the two roots above.
  print -r -- "$root"
}

# Proves a candidate path is the base itself or a descendant of it.
_dev_within_root() {
  local base="${1:A}"
  local candidate="${2:A}"

  [[ -n "$base" && -n "$candidate" ]] || return 1
  [[ "$candidate" == "$base" || "$candidate" == "$base"/* ]]
}

# --- Command metadata -------------------------------------------------------

# External binaries a command cannot run without. Commands that resolve their
# own backend at runtime (ruff, bandit, markdownlint) are deliberately absent:
# their public contract documents an ordered fallback chain instead. So is
# the metadata interpreter: python3 may be too old while python3.12 or a
# uv-managed Python qualifies, so the commands that parse pyproject.toml ask
# _dev_require_python_toml instead.
# Aggregates have no blanket dependency: each applicable child checks its own
# backend, so an unavailable tool cannot block unrelated maintenance steps.
_dev_cmd_deps() {
  local command_name="${1:-}"
  local output_mode="${2:-stdout}"
  local dependencies=""

  case "$command_name" in
    dev-update-deps)          dependencies="uv,curl" ;;
    dev-update-lock)          dependencies="uv" ;;
    dev-update-precommit)     dependencies="uv" ;;
    dev-update-actions)       dependencies="git" ;;
    dev-update-python)        dependencies="uv" ;;
    dev-update-terraform)     dependencies="terraform" ;;
    dev-update-tflint)        dependencies="tflint" ;;
    dev-check-outdated)       dependencies="uv" ;;
    dev-run-tflint)           dependencies="tflint" ;;
  esac

  REPLY="$dependencies"
  case "$output_mode" in
    stdout) print -r -- "$dependencies" ;;
    reply) ;;
    *)
      _dev_error "Invalid command-dependency output mode."
      return 2
      ;;
  esac
}

# Commands exposed by --multi. This allowlist is deliberately narrower than
# the dispatcher: entries must be independent, eligible with no arguments, and
# free of nested orchestration or environment lifecycle changes. Eligibility
# does not imply that project-controlled tools cannot execute code or create
# their documented artifacts.
_dev_command_batch_safe() {
  case "$1" in
    dev-check-health|dev-check-outdated\
      |dev-run-ruff|dev-run-shellcheck|dev-run-markdownlint|dev-run-tflint\
      |dev-run-tests|dev-run-audit|dev-run-bandit)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

# Shallow Node tool availability for menu annotations. Authoritative runner
# resolution remains inside the public command after argument parsing.
_dev_node_tool_available() {
  local tool_name="$1" REPLY=""
  local project_bin="${PWD:A}/node_modules/.bin/${tool_name}"

  [[ -f "$project_bin" && -x "$project_bin" ]] \
    && ! _dev_command_unusable "$tool_name" "$project_bin" && return 0
  _dev_have_command "$tool_name" && return 0
  [[ "$DEV_ALLOW_EPHEMERAL" == "1" ]] && _dev_have_command npx
}

# Caches status-only menu probes when _dev_menu_rows provides its dynamically
# scoped associative cache. Outside one render, probes stay live so PATH and
# project state changes remain visible in long-lived shells.
_dev_menu_cached_probe() {
  local cache_key="${1:-}"
  shift

  local -i cache_active=0
  if (( ${+_dev_menu_probe_cache} )) \
    && [[ "${(t)_dev_menu_probe_cache}" == association* ]]; then
    cache_active=1
  fi

  if (( cache_active && ${+_dev_menu_probe_cache[$cache_key]} )); then
    return "${_dev_menu_probe_cache[$cache_key]}"
  fi

  local -i probe_status=0
  "$@" || probe_status=$?
  if (( cache_active )); then
    _dev_menu_probe_cache[$cache_key]="$probe_status"
  fi
  return "$probe_status"
}

_dev_menu_probe_command() {
  _dev_have_command "$1"
}

_dev_menu_command_available() {
  local command_name="$1"
  _dev_menu_cached_probe \
    "command:${command_name}" _dev_menu_probe_command "$command_name"
}

_dev_menu_probe_project_venv() {
  local project_root="${PWD:A}"
  local venv_directory="${project_root}/.venv"

  [[ -d "$venv_directory" && ! -L "$venv_directory" \
    && "${venv_directory:a}" == "${venv_directory:A}" ]]
}

_dev_menu_project_venv_available() {
  _dev_menu_cached_probe \
    "path:project-venv" _dev_menu_probe_project_venv
}

# Advisory menu probes never execute project code. A project-local executable
# is considered available only when .venv/bin is a real directory and the
# executable resolves back inside that same project environment.
_dev_menu_probe_project_executable() {
  setopt LOCAL_OPTIONS EXTENDED_GLOB

  local tool_name="${1:-}"
  [[ "$tool_name" == [a-zA-Z0-9][a-zA-Z0-9_.-]# ]] || return 1
  _dev_menu_project_venv_available || return 1

  local project_root="${PWD:A}"
  local venv_directory="${project_root}/.venv"
  local bin_directory="${venv_directory}/bin"
  local candidate="${bin_directory}/${tool_name}"
  local resolved_candidate=""

  [[ -d "$bin_directory" && ! -L "$bin_directory" \
    && "${bin_directory:A}" == "${venv_directory}/bin" \
    && -f "$candidate" && -x "$candidate" ]] || return 1

  resolved_candidate="${candidate:A}"
  local REPLY=""
  [[ -f "$resolved_candidate" && -x "$resolved_candidate" \
    && "$resolved_candidate" == "${venv_directory}/"* ]] \
    && ! _dev_command_unusable "$tool_name" "$candidate"
}

_dev_menu_project_executable_available() {
  local tool_name="$1"
  _dev_menu_cached_probe \
    "path:project-executable:${tool_name}" \
    _dev_menu_probe_project_executable "$tool_name"
}

_dev_menu_python_tool_available_shallow() {
  local tool_name="$1"

  _dev_menu_project_executable_available "$tool_name" && return 0
  _dev_menu_command_available "$tool_name" && return 0
  [[ "$DEV_ALLOW_EPHEMERAL" == "1" ]] \
    && _dev_menu_command_available uvx
}

# Shallow counterpart of _dev_python_toml_resolve: it never starts Python, so
# it reports "missing" only when no resolver candidate exists at all, the
# case in which a metadata command certainly cannot run. Present candidates
# are not proven to be Python 3.11+.
_dev_menu_probe_python_toml() {
  local REPLY
  _dev_python_on_path shallow && return 0
  _dev_menu_command_available uv && return 0
  _dev_menu_project_venv_available \
    && [[ -x "${PWD:A}/.venv/bin/python" ]]
}

# Human-readable, comma-separated list of shallow unmet requirements for a
# command. Each requirement is a tool name, qualified with "in .venv" when only
# the project environment can satisfy it; how to provide a tool, including the
# ephemeral-runner opt-in, is explained by the command itself and the header's
# state line (docs/menu-spec.md). Advisory probes inspect commands and bounded
# paths only; each public command performs authoritative metadata and
# environment checks after its argument parser accepts the invocation. The
# optional `reply` mode sets REPLY instead of writing the list, avoiding a
# per-row subshell while preserving the default stdout API.
_dev_menu_missing_requirements() {
  local command_name="$1"
  local output_mode="${2:-stdout}"
  local -a missing=()
  local deps dep

  _dev_cmd_deps "$command_name" reply || return $?
  deps="$REPLY"
  if [[ -n "$deps" ]]; then
    for dep in ${(s:,:)deps}; do
      _dev_menu_command_available "$dep" || missing+=("$dep")
    done
  fi

  case "$command_name" in
    dev-update-deps|dev-update-precommit|dev-update-actions\
      |dev-check-outdated)
      if ! _dev_menu_cached_probe \
        "python:toml" _dev_menu_probe_python_toml; then
        missing+=("Python 3.11+")
      fi
      ;;
    dev-run-markdownlint)
      if ! _dev_menu_cached_probe \
        "node-tool:markdownlint" _dev_node_tool_available markdownlint; then
        missing+=("markdownlint")
      fi
      ;;
    dev-run-ruff|dev-run-ruff-format)
      if ! _dev_menu_python_tool_available_shallow ruff; then
        missing+=("ruff")
      fi
      ;;
    dev-run-audit)
      if ! _dev_menu_project_executable_available pip-audit; then
        missing+=("pip-audit in .venv")
      fi
      ;;
    dev-run-bandit)
      if ! _dev_menu_python_tool_available_shallow bandit; then
        missing+=("bandit")
      fi
      ;;
    dev-run-hooks)
      if ! _dev_menu_project_executable_available pre-commit; then
        missing+=("pre-commit in .venv")
      fi
      ;;
    dev-run-tests)
      if ! _dev_menu_project_executable_available pytest; then
        missing+=("pytest in .venv")
      fi
      ;;
    dev-run-coverage)
      if ! _dev_menu_project_executable_available pytest; then
        missing+=("pytest in .venv")
      fi
      if ! _dev_menu_project_executable_available coverage; then
        missing+=("pytest-cov or coverage in .venv")
      fi
      ;;
    dev-update-python)
      _dev_menu_project_venv_available || missing+=(".venv")
      ;;
  esac

  local missing_text="${(j:, :)missing}"
  REPLY="$missing_text"
  case "$output_mode" in
    stdout)
      [[ -n "$missing_text" ]] && print -r -- "$missing_text"
      ;;
    reply) ;;
    *)
      _dev_error "Invalid menu-requirement output mode."
      return 2
      ;;
  esac
  return 0
}

# Authoritative dependency gate. Never prompts: a missing dependency is
# reported with a safe next step and the command fails closed.
_dev_verify_deps() {
  local command_name="$1"
  local deps dep
  local -a missing=()

  deps=$(_dev_cmd_deps "$command_name")
  [[ -z "$deps" ]] && return 0

  local -i lookup_status=0
  for dep in ${(s:,:)deps}; do
    lookup_status=0
    _dev_have_command "$dep" || lookup_status=$?
    (( lookup_status > 1 )) && return "$lookup_status"
    (( lookup_status )) && missing+=("$dep")
  done

  (( ${#missing[@]} == 0 )) && return 0

  _dev_error \
    "Missing required dependency: ${(j:, :)missing} to run '$command_name'"
  for dep in "${missing[@]}"; do
    _dev_command_unusable_hint "$dep"
  done
  _dev_info "Install ${(j:, :)missing} with the package manager for this host."
  return 1
}

# --- Menu helpers (canonical: args = output positions) -----------------------

_dev_menu_validate_fields() {
  local field
  for field in "$@"; do
    if [[ "$field" == *'|'* || "$field" == *$'\n'* || "$field" == *$'\r'* \
      || "$field" == *$'\0'* ]]; then
      _dev_error \
        "Invalid menu field: pipe, LF, CR, and NUL characters are not allowed."
      return 2
    fi
  done
}

_dev_menu_section() {
  (( $# >= 1 && $# <= 2 )) || {
    _dev_error "A menu section requires a title and optional description."
    return 2
  }

  local title="${1:-}"
  local description="${2:-}"
  [[ -n "$title" ]] || {
    _dev_error "A menu section title cannot be empty."
    return 2
  }
  _dev_menu_validate_fields "$title" "$description" || return $?

  printf "── %s ──|:|%s\n" "$title" "$description"
}

_dev_menu_entry() {
  (( $# == 3 )) || {
    _dev_error "A menu entry requires label, command, and description fields."
    return 2
  }

  local label="${1:-}"
  local command_name="${2:-}"
  local description="${3:-}"
  if [[ -z "$label" || -z "$command_name" || -z "$description" ]]; then
    _dev_error "Menu entry fields cannot be empty."
    return 2
  fi
  _dev_menu_validate_fields "$label" "$command_name" "$description" || return $?

  local REPLY
  _dev_menu_missing_requirements "$command_name" reply || return $?
  local missing="$REPLY"

  # docs/menu-spec.md: an unavailable action keeps its command field and is
  # marked by a leading circle plus the requirement written in text.
  if [[ -n "$missing" ]]; then
    printf "  ○ %s (missing: %s)|%s|%s\n" \
      "$label" "$missing" "$command_name" "$description"
  else
    printf "  %s|%s|%s\n" "$label" "$command_name" "$description"
  fi
}

# --- fzf preset for the dev suite -------------------------------------------
# Options are constructed at invocation time so a standalone source never
# evaluates the core theme helper and configuration stays live.

_dev_fzf() {
  local -a fzf_arguments=(
    --height=80%
    --layout=reverse
    --border=rounded
    --delimiter='[|]'
    --with-nth=1
    --pointer='▶'
    --preview='case {2} in :) printf "%s\n" {3} ;; *) printf "Command: %s\n\n%s\n" {2} {3} ;; esac'
    --preview-window='down:4:wrap'
  )

  fzf_arguments+=('--color=16,fg:-1,bg:-1,fg+:-1,bg+:-1,border:-1:dim,info:yellow')

  if typeset -f _zdx_fzf_color_opts &>/dev/null; then
    local theme_option
    theme_option=$(_zdx_fzf_color_opts)
    [[ -n "$theme_option" ]] && fzf_arguments+=("$theme_option")
  fi

  # Compatibility settings are local to this picker and never change the shell.
  local -a terminal_options=()
  local terminal_locale="${LC_ALL:-${LC_CTYPE:-${LANG:-C}}}"
  if [[ -n "${ZDX_FZF_PLAIN:-}" || "$terminal_locale" == C \
    || "$terminal_locale" == POSIX || "${TERM:-}" == dumb ]]; then
    terminal_options+=(--no-unicode '--pointer=>' '--marker=+')
  fi
  if [[ -n "${NO_COLOR:-}" || -n "${ZDX_FZF_PLAIN:-}" \
    || "${TERM:-}" == dumb ]]; then
    terminal_options+=(--no-color)
  fi

  # fzf with templates hides the delimiter that trails a single shown field.
  local REPLY=""
  if typeset -f _zdx_fzf_nth_template_option &>/dev/null \
    && _zdx_fzf_nth_template_option "${fzf_arguments[@]}" "$@"; then
    terminal_options+=("$REPLY")
  fi

  FZF_DEFAULT_OPTS='' FZF_DEFAULT_OPTS_FILE='' FZF_DEFAULT_COMMAND='' \
    SHELL=/bin/sh fzf "${fzf_arguments[@]}" "$@" "${terminal_options[@]}"
}

_dev_fzf_rc_is_cancel() {
  (( $1 == 1 || $1 == 130 ))
}

# Validates a picker temporary root: an absolute, canonical, non-symlink
# directory of the current user that no other user can write, or a root-owned
# sticky shared directory such as /tmp. REPLY holds the result.
# REPLY is the canonical directory for an absolute, already-normalized path.
# Every link met while resolving it, including the links that a target
# reaches (at most 40), is accepted only as a root-owned system alias, such as
# macOS /var and /tmp, or above the final directory when the current user owns
# it inside a directory owned by root or the current user that no other user
# can write. This mirrors the core _zdx_resolve_trusted_dir so the
# suite stays sourceable on its own; picker, update-workspace, and PyPI-cache
# roots all resolve TMPDIR through it.
_dev_resolve_trusted_dir() {
  emulate -L zsh
  zmodload -F zsh/stat b:zstat 2>/dev/null || return 1
  local requested="${1-}"
  REPLY=""
  while [[ "$requested" != / && "$requested" == */ ]]; do
    requested="${requested%/}"
  done
  [[ -n "$requested" && "$requested" == /* \
    && "$requested" == "${requested:a}" ]] || return 1

  local -A root_state=() link_state=() parent_state=()
  zstat -LH root_state -- / 2>/dev/null || return 1
  local -a pending=("${(@s:/:)requested}")
  local resolved="" component="" link_text=""
  local -i links=0
  while (( ${#pending} )); do
    component="${pending[1]}"
    shift pending
    case "$component" in
      ""|.) continue ;;
      ..) resolved="${resolved%/*}"; continue ;;
    esac
    if [[ ! -L "$resolved/$component" ]]; then
      resolved+="/$component"
      continue
    fi
    (( ++links <= 40 )) || return 1
    link_state=()
    zstat -LH link_state -- "$resolved/$component" 2>/dev/null || return 1
    if (( link_state[uid] != root_state[uid] )); then
      (( ${#${(@)pending:#(|.)}} && link_state[uid] == EUID )) || return 1
      parent_state=()
      zstat -LH parent_state -- "${resolved:-/}" 2>/dev/null || return 1
      (( parent_state[uid] == root_state[uid] || parent_state[uid] == EUID )) \
        && _dev_owner_only_write "${parent_state[uid]}" \
          "${parent_state[gid]}" "${parent_state[mode]}" || return 1
    fi
    link_text="${link_state[link]-}"
    [[ -n "$link_text" ]] || return 1
    [[ "$link_text" == /* ]] && resolved=""
    pending=("${(@s:/:)link_text}" "${pending[@]}")
  done
  [[ -n "$resolved" ]] || resolved=/
  local canonical="${requested:A}"
  if [[ "$resolved" != "$canonical" ]]; then
    # A volume that ignores letter case, such as APFS, reports its stored
    # spelling. Accept only that difference, and only for the same directory.
    () { local LC_ALL=C; [[ "${resolved:l}" == "${canonical:l}" ]] } \
      && [[ "$resolved" -ef "$canonical" ]] || return 1
  fi
  [[ -d "$resolved" && ! -L "$resolved" ]] || return 1
  REPLY="$canonical"
}

# REPLY is the canonical temporary root; the ownership and sticky checks
# apply to the canonical directory.
_dev_temp_parent_safe() {
  emulate -L zsh
  zmodload -F zsh/stat b:zstat 2>/dev/null || return 1
  local temp_parent="${1:-}"
  REPLY=""

  _dev_resolve_trusted_dir "$temp_parent" || return 1
  temp_parent="$REPLY"
  REPLY=""
  [[ -n "$temp_parent" && "$temp_parent" == /* \
    && "$temp_parent" == "${temp_parent:a}" \
    && "$temp_parent" == "${temp_parent:A}" \
    && -d "$temp_parent" && ! -L "$temp_parent" ]] || return 1

  local -A root_state=() parent_state=()
  zstat -LH root_state -- / 2>/dev/null \
    && zstat -LH parent_state -- "$temp_parent" 2>/dev/null || return 1
  if (( parent_state[uid] == EUID )) \
    && _dev_owner_only_write "${parent_state[uid]}" "${parent_state[gid]}" \
      "${parent_state[mode]}"; then
    :
  elif (( parent_state[uid] == root_state[uid] \
    && (parent_state[mode] & 8#1000) != 0 \
    && (parent_state[mode] & 8#2) != 0 )); then
    :
  else
    return 1
  fi
  _dev_temp_ancestors_trusted "$temp_parent" || return 1
  REPLY="$temp_parent"
}

# Runs one Developer picker in the terminal foreground and captures its
# selection privately: REPLY is the selection and the status is the picker's
# own, or 125 when the capture failed or was refused. The core
# _zdx_picker_capture owns the implementation; _dev_picker_capture below is its
# generated copy for a shell without the core.
_dev_fzf_capture() {
  # The write limit puts the actual picker in a foreground subshell.
  # Cache its template capability here so later picks reuse the answer.
  if (( ${+functions[_zdx_fzf_nth_template_option]} )); then
    _zdx_fzf_nth_template_option --with-nth=1 "$@" || :
  fi
  local -a zpc_options=(
    --max-bytes 65536 --write-limit --tag dev --noun Developer --error _dev_error
    --picker _dev_fzf --temp-root _dev_temp_parent_safe
  )
  if (( ${+functions[_zdx_picker_capture]} )); then
    _zdx_picker_capture "${zpc_options[@]}" -- "$@"
  else
    _dev_picker_capture "${zpc_options[@]}" -- "$@"
  fi
}

# >>> zdx-primitive picker-capture
# Runs one picker synchronously in the terminal foreground and captures only
# its selection stdout. The result file lives in a private mode-700
# directory below the validated temporary root, is opened without following
# links, and must keep its identity (device, inode, mode, owner, and one
# link) and stay within the byte limit. REPLY is the selection and the
# status is the picker's own. Status 125 means the capture failed or was
# refused: a private directory or file could not be created or verified, the
# result changed or grew past the limit, it could not be read, cleanup could
# not prove it removed only its own files, or a failed picker returned data.
# The one exception is the --expect key line that fzf prints when nothing
# matches (status 1): it carries no selection, so REPLY stays empty and the
# status stays 1. --write-limit also caps the file while the picker writes:
# the picker then runs in a synchronous foreground subshell whose soft and
# hard file-size limits are lowered to the byte limit, and a picker stopped
# by SIGXFSZ keeps that exact status with an empty REPLY. Generated copies in
# the suite common files keep a suite working without the core;
# `just sync-primitives` writes them.
# Usage: _dev_picker_capture [--max-bytes N] [--write-limit] --tag TAG \
#          --noun TEXT --error FUNCTION --picker FUNCTION \
#          --temp-root FUNCTION -- [picker-argument...]
_dev_picker_capture() {
  emulate -L zsh
  unsetopt force_float
  local MATCH="" MBEGIN=0 MEND=0
  local -a match=() mbegin=() mend=()
  REPLY=""
  local zpc_tag="" zpc_noun="" zpc_error_function="" zpc_picker_function=""
  local zpc_temp_root_function=""
  local -i zpc_max_bytes=65536 zpc_write_limit=0
  while (( $# > 0 )); do
    (( $# >= 2 )) || [[ "$1" == (--|--write-limit) ]] || return 2
    case "$1" in
      --write-limit) zpc_write_limit=1; shift ;;
      --max-bytes)
        [[ "${2-}" == <1-16777216> ]] || return 2
        zpc_max_bytes="$2"
        shift 2
        ;;
      --tag) zpc_tag="${2-}"; shift 2 ;;
      --noun) zpc_noun="${2-}"; shift 2 ;;
      --error) zpc_error_function="${2-}"; shift 2 ;;
      --picker) zpc_picker_function="${2-}"; shift 2 ;;
      --temp-root) zpc_temp_root_function="${2-}"; shift 2 ;;
      --) shift; break ;;
      *) return 2 ;;
    esac
  done
  [[ "$zpc_tag" =~ '^[a-z0-9]+(-[a-z0-9]+)*$' \
    && -n "$zpc_noun" && "$zpc_noun" != *[[:cntrl:]]* \
    && "$zpc_error_function" =~ '^_[a-z0-9_]+$' \
    && "$zpc_picker_function" =~ '^_[a-z0-9_]+$' \
    && "$zpc_temp_root_function" =~ '^_[a-z0-9_]+$' ]] \
    && (( ${+functions[$zpc_error_function]} && ${+functions[$zpc_picker_function]} \
      && ${+functions[$zpc_temp_root_function]} )) || return 2

  { zmodload -F zsh/stat b:zstat && zmodload zsh/system; } 2>/dev/null || {
    "$zpc_error_function" "Zsh file-descriptor support is required for $zpc_noun pickers."
    return 125
  }
  "$zpc_temp_root_function" "${TMPDIR:-/tmp}" 2>/dev/null || {
    "$zpc_error_function" "Refusing an unsafe temporary root for $zpc_noun pickers."
    return 125
  }
  local zpc_temp_root="${REPLY%/}"
  REPLY=""
  [[ -n "$zpc_temp_root" && "$zpc_temp_root" == /* ]] || {
    "$zpc_error_function" "Refusing an unsafe temporary root for $zpc_noun pickers."
    return 125
  }

  local zpc_capture_dir="" zpc_capture_file="" zpc_selection="" zpc_chunk=""
  local zpc_directory_identity="" zpc_file_identity=""
  local zpc_read_options=nofollow,cloexec
  local -i zpc_write_fd=-1 zpc_read_fd=-1 zpc_picker_rc=125 zpc_operation_rc=125
  local -i zpc_read_rc=0 zpc_read_bytes=0 zpc_chunk_bytes=0 zpc_cleanup_failed=0
  local -A zpc_directory_state=() zpc_file_state=()

  zpc_capture_dir=$(umask 077; command mktemp -d \
    "$zpc_temp_root/zdx-${zpc_tag}-fzf.XXXXXX" 2>/dev/null) || {
    "$zpc_error_function" "Could not create a private $zpc_noun picker directory."
    return 125
  }
  {
    if [[ "$zpc_capture_dir" != "${zpc_capture_dir:a}" \
      || "$zpc_capture_dir" != "${zpc_capture_dir:A}" \
      || "${zpc_capture_dir:h}" != "$zpc_temp_root" \
      || "${zpc_capture_dir:t}" != zdx-${zpc_tag}-fzf.?????? \
      || ! -d "$zpc_capture_dir" || -L "$zpc_capture_dir" ]] \
      || ! zstat -LH zpc_directory_state -- "$zpc_capture_dir" 2>/dev/null \
      || (( (zpc_directory_state[mode] & 8#170000) != 8#040000 \
        || zpc_directory_state[uid] != EUID \
        || (zpc_directory_state[mode] & 8#777) != 8#700 )); then
      "$zpc_error_function" "Refusing an unsafe $zpc_noun picker directory."
      return 125
    fi
    zpc_directory_identity="${zpc_directory_state[device]}:${zpc_directory_state[inode]}:"\
"${zpc_directory_state[mode]}:${zpc_directory_state[uid]}"

    zpc_capture_file=$(umask 077; command mktemp \
      "$zpc_capture_dir/result.XXXXXX" 2>/dev/null) || {
      "$zpc_error_function" "Could not create a private $zpc_noun picker result."
      return 125
    }
    if [[ "$zpc_capture_file" != "${zpc_capture_file:a}" \
      || "$zpc_capture_file" != "${zpc_capture_file:A}" \
      || "${zpc_capture_file:h}" != "$zpc_capture_dir" \
      || "${zpc_capture_file:t}" != result.?????? \
      || ! -f "$zpc_capture_file" || -L "$zpc_capture_file" ]] \
      || ! zstat -LH zpc_file_state -- "$zpc_capture_file" 2>/dev/null \
      || (( (zpc_file_state[mode] & 8#170000) != 8#100000 \
        || zpc_file_state[uid] != EUID || zpc_file_state[nlink] != 1 \
        || (zpc_file_state[mode] & 8#777) != 8#600 || zpc_file_state[size] != 0 )); then
      "$zpc_error_function" "Refusing an unsafe $zpc_noun picker result."
      return 125
    fi
    zpc_file_identity="${zpc_file_state[device]}:${zpc_file_state[inode]}:"\
"${zpc_file_state[mode]}:${zpc_file_state[uid]}:${zpc_file_state[nlink]}"

    if ! sysopen -w -o nofollow,cloexec -u zpc_write_fd \
      -- "$zpc_capture_file" 2>/dev/null; then
      "$zpc_error_function" "Could not open the $zpc_noun picker result safely."
      return 125
    fi
    if (( zpc_write_limit )); then
      (
        limit -s filesize "$(( (zpc_max_bytes + 1023) / 1024 ))k" || exit 125
        limit -hs filesize "$(( (zpc_max_bytes + 1023) / 1024 ))k" || exit 125
        "$zpc_picker_function" "$@"
      ) 1>&$(( zpc_write_fd ))
    else
      "$zpc_picker_function" "$@" 1>&$(( zpc_write_fd ))
    fi
    zpc_picker_rc=$?
    exec {zpc_write_fd}>&-
    zpc_write_fd=-1

    zpc_directory_state=()
    zpc_file_state=()
    if ! zstat -LH zpc_directory_state -- "$zpc_capture_dir" 2>/dev/null \
      || [[ "${zpc_directory_state[device]}:${zpc_directory_state[inode]}:"\
"${zpc_directory_state[mode]}:${zpc_directory_state[uid]}" != "$zpc_directory_identity" ]] \
      || ! zstat -LH zpc_file_state -- "$zpc_capture_file" 2>/dev/null \
      || [[ "${zpc_file_state[device]}:${zpc_file_state[inode]}:${zpc_file_state[mode]}:"\
"${zpc_file_state[uid]}:${zpc_file_state[nlink]}" != "$zpc_file_identity" ]] \
      || (( zpc_file_state[size] < 0 || zpc_file_state[size] > zpc_max_bytes )); then
      "$zpc_error_function" "The $zpc_noun picker result changed or exceeded its limit."
      return 125
    fi
    # Zsh before 5.9 cannot open without waiting. The picker inherits the write
    # end above, which therefore keeps blocking mode.
    [[ "$ZSH_VERSION" != (5.<9->*|<6->.*) ]] || zpc_read_options+=,nonblock
    if ! sysopen -r -o "$zpc_read_options" -u zpc_read_fd \
      -- "$zpc_capture_file" 2>/dev/null; then
      "$zpc_error_function" "Could not read the $zpc_noun picker result safely."
      return 125
    fi
    # The sysread builtin reads the result: $(<&fd) would run the host's
    # external cat, and not every cat reports a failed read. Status 5 marks
    # the end of the file. No read asks for more than one byte past the size
    # checked above, and a result of any other size counts as a failed read.
    while (( zpc_read_rc == 0 )); do
      zpc_chunk=""
      zpc_chunk_bytes=0
      sysread -c zpc_chunk_bytes -i "$zpc_read_fd" \
        -s "$(( zpc_file_state[size] - zpc_read_bytes + 1 ))" \
        zpc_chunk 2>/dev/null || zpc_read_rc=$?
      if (( zpc_read_rc == 0 )); then
        zpc_read_bytes+=zpc_chunk_bytes
        zpc_selection+="$zpc_chunk"
        (( zpc_chunk_bytes > 0 && zpc_read_bytes <= zpc_file_state[size] )) \
          || zpc_read_rc=1
      fi
    done
    (( zpc_read_rc == 5 && zpc_read_bytes == zpc_file_state[size] )) && zpc_read_rc=0
    exec {zpc_read_fd}>&-
    zpc_read_fd=-1
    if (( zpc_read_rc != 0 )); then
      "$zpc_error_function" "Could not read the $zpc_noun picker result."
      zpc_selection=""
    elif (( zpc_write_limit && zpc_picker_rc == 128 + ${signals[(i)XFSZ]} - 1 )); then
      "$zpc_error_function" "The $zpc_noun picker output exceeded $zpc_max_bytes bytes."
      zpc_selection=""
      zpc_operation_rc=$zpc_picker_rc
    elif (( zpc_picker_rc != 0 && zpc_file_state[size] > 0 )); then
      # Check the exact bytes before trimming. A no-match may carry just
      # one terminated line, either Enter or a key named by --expect.
      local zpc_keys="" zpc_key=""
      local -i zpc_index=0
      if (( zpc_picker_rc == 1 )); then
        for (( zpc_index=1; zpc_index <= $#; ++zpc_index )); do
          case "$argv[zpc_index]" in
            --expect) zpc_keys="${argv[zpc_index+1]-}" ;;
            --expect=*) zpc_keys="${argv[zpc_index]#--expect=}" ;;
          esac
        done
        if [[ -n "$zpc_keys" && "$zpc_keys" != *[[:cntrl:]]* ]]; then
          for zpc_key in "" "${(@s:,:)zpc_keys}"; do
            [[ "$zpc_selection" == "$zpc_key"$'\n' ]] && zpc_operation_rc=1
          done
        fi
      fi
      if (( zpc_operation_rc != 1 )); then
        "$zpc_error_function" "A failed $zpc_noun picker returned unexpected data."
      fi
      zpc_selection=""
    else
      # Remove every trailing newline, as command substitution does.
      () {
        setopt LOCAL_OPTIONS EXTENDED_GLOB NO_MULTIBYTE
        local -a match=() mbegin=() mend=()
        if [[ "$zpc_selection" == (#b)(*[^$'\n'])$'\n'# ]]; then
          zpc_selection="${match[1]}"
        else
          zpc_selection=""
        fi
      }
      zpc_operation_rc=$zpc_picker_rc
    fi
  } always {
    (( zpc_write_fd >= 0 )) && exec {zpc_write_fd}>&-
    (( zpc_read_fd >= 0 )) && exec {zpc_read_fd}>&-
    if [[ -n "$zpc_file_identity" ]]; then
      zpc_file_state=()
      if [[ -f "$zpc_capture_file" && ! -L "$zpc_capture_file" ]] \
        && zstat -LH zpc_file_state -- "$zpc_capture_file" 2>/dev/null \
        && [[ "${zpc_file_state[device]}:${zpc_file_state[inode]}:${zpc_file_state[mode]}:"\
"${zpc_file_state[uid]}:${zpc_file_state[nlink]}" == "$zpc_file_identity" ]]; then
        command rm -f -- "$zpc_capture_file" 2>/dev/null || zpc_cleanup_failed=1
      else
        zpc_cleanup_failed=1
      fi
    elif [[ -n "$zpc_capture_file" ]]; then
      zpc_cleanup_failed=1
    fi
    if [[ -n "$zpc_directory_identity" ]]; then
      zpc_directory_state=()
      if [[ -d "$zpc_capture_dir" && ! -L "$zpc_capture_dir" ]] \
        && zstat -LH zpc_directory_state -- "$zpc_capture_dir" 2>/dev/null \
        && [[ "${zpc_directory_state[device]}:${zpc_directory_state[inode]}:"\
"${zpc_directory_state[mode]}:${zpc_directory_state[uid]}" == "$zpc_directory_identity" ]]; then
        command rmdir -- "$zpc_capture_dir" 2>/dev/null || zpc_cleanup_failed=1
      else
        zpc_cleanup_failed=1
      fi
    else
      zpc_cleanup_failed=1
    fi
    (( zpc_cleanup_failed == 0 )) || zpc_operation_rc=125
  }

  REPLY="$zpc_selection"
  return $zpc_operation_rc
}
# <<< zdx-primitive picker-capture

# --- Delegation to owning suites --------------------------------------------
# Host package and tool lifecycle is owned by the sys suite. Dev forwards only
# narrowly scoped public operations, such as the dev-update-all host uv step,
# and never sources sys-private helpers.
_dev_delegate_sys() {
  local command_name="$1"
  shift

  if ! typeset -f sys-menu &>/dev/null; then
    _dev_error "sys-menu is unavailable; cannot delegate '$command_name'."
    return 1
  fi

  _dev_debug "Delegating $command_name to the sys suite."
  if (( ${+functions[_zdx_delegate]} )); then
    _zdx_delegate sys-menu "$command_name" "$@"
  else
    sys-menu "$command_name" "$@"
  fi
}

# Runs selected batch-safe tasks in order as aggregate steps for dev-menu
# --multi. A failing task does not stop the batch, so the summary covers every
# task; an interruption stops it. Each task keeps its own output. Status: 0
# when every task succeeded, 1 when any failed, or the status of an
# interrupted task.
# Usage: _dev_run_task_batch <title> <task...>
_dev_run_task_batch() {
  local title="${1:-Selected Tasks}"
  shift
  local -a tasks=("$@") summary_records=() failed_tasks=() reply=()
  local -i total=${#tasks[@]} index=0 failures=0 interrupted_status=0
  local -i passed_tasks=0 skipped_tasks=0
  local -i task_status=0
  local task outcome detail seconds REPLY

  _dev_header "$title"
  for task in "${tasks[@]}"; do
    (( ++index ))
    if (( interrupted_status )); then
      summary_records+=("$task"$'\tnot-run\t\tbatch interrupted')
      continue
    fi
    # The first banner follows the heading's blank line directly.
    if (( index == 1 )); then
      _dev_step_banner --first "$index" "$total" "$task"
    else
      _dev_step_banner "$index" "$total" "$task"
    fi
    task_status=0
    _dev_step_exec _dev_dispatch "$task" \
      || task_status=$?
    # The public callback may have changed KSH_ARRAYS. Interpret the result
    # tuple under Zsh's indexing rules without changing its caller's options.
    () {
      emulate -L zsh
      outcome="${reply[1]:-done}"
      detail="${reply[2]:-}"
      seconds="${reply[3]:-}"
    }
    # A quality gate that finishes without its own result has passed.
    [[ "$outcome" == done && "$task" == dev-run-* ]] && outcome=passed
    _dev_step_result "$index" "$total" "$task" "$outcome" "$detail" "$seconds"
    summary_records+=("$task"$'\t'"$outcome"$'\t'"$seconds"$'\t'"$detail")
    if (( task_status == 0 )); then
      if [[ "$outcome" == skipped || "$outcome" == not-run ]]; then
        (( ++skipped_tasks ))
      else
        (( ++passed_tasks ))
      fi
      continue
    fi
    (( ++failures ))
    if (( task_status == 130 || task_status == 143 )); then
      interrupted_status=$task_status
    else
      failed_tasks+=("$task")
    fi
  done

  # Tasks keep the caller's options; the summary of their results does not.
  () {
    emulate -L zsh
    _dev_print_step_summary "Task Summary" "${summary_records[@]}"
    _dev_count_noun "$total" task
    if (( interrupted_status )); then
      _dev_error \
        "Tasks were interrupted (status $interrupted_status); later tasks did not run."
      return $interrupted_status
    fi
    if (( failures == 0 )); then
      if (( skipped_tasks && ! passed_tasks )); then
        _dev_count_noun "$skipped_tasks" task
        _dev_info "$REPLY skipped."
      elif (( skipped_tasks )); then
        _dev_count_noun "$passed_tasks" task
        local passed_label="$REPLY"
        _dev_count_noun "$skipped_tasks" task
        _dev_info "$passed_label completed; $REPLY skipped."
      elif (( total == 1 )); then
        _dev_success "The only task completed successfully."
      else
        _dev_success "All $REPLY completed successfully."
      fi
      return 0
    fi
    _dev_error "$failures of $REPLY failed."
    _dev_info "Run a failing task directly:"
    local failed_task
    for failed_task in "${(@u)failed_tasks}"; do
      _dev_dim "dev-menu $failed_task"
    done
    return 1
  }
}

# --- Dispatch (case-based; arms ARE the allowlist) --------------------------

_dev_dispatch() {
  local command_name="${1:-}"
  (( $# > 0 )) && shift

  # Dynamically visible to _dev_require_command. The public command parses
  # first, then its first operational dependency request runs metadata checks
  # once for this dispatch.
  local _DEV_DISPATCH_COMMAND="$command_name"
  local -i _DEV_DISPATCH_DEPS_CHECKED=0
  # The metadata interpreter is resolved at most once per command run.
  (( ${+_DEV_RUN_PYTHON} )) || local _DEV_RUN_PYTHON=""

  case "$command_name" in
    # --- Inspection ---------------------------------------------------------
    dev-check-health)
      _dev_timed "dev:dev-check-health" dev-check-health "$@"
      ;;
    dev-check-outdated)
      _dev_timed "dev:dev-check-outdated" dev-check-outdated "$@"
      ;;

    # --- Quality gates ------------------------------------------------------
    dev-run-all-checks)
      _dev_timed "dev:dev-run-all-checks" dev-run-all-checks "$@"
      ;;
    dev-run-hooks)
      _dev_timed "dev:dev-run-hooks" dev-run-hooks "$@"
      ;;
    dev-check-types)
      _dev_timed "dev:dev-check-types" dev-check-types "$@"
      ;;
    dev-run-ruff)
      _dev_timed "dev:dev-run-ruff" dev-run-ruff "$@"
      ;;
    dev-run-ruff-format)
      _dev_timed "dev:dev-run-ruff-format" dev-run-ruff-format "$@"
      ;;
    dev-run-shellcheck)
      _dev_timed "dev:dev-run-shellcheck" dev-run-shellcheck "$@"
      ;;
    dev-run-markdownlint)
      _dev_timed "dev:dev-run-markdownlint" dev-run-markdownlint "$@"
      ;;
    dev-run-tflint)
      _dev_timed "dev:dev-run-tflint" dev-run-tflint "$@"
      ;;

    # --- Tests --------------------------------------------------------------
    dev-run-tests)
      _dev_timed "dev:dev-run-tests" dev-run-tests "$@"
      ;;
    dev-run-coverage)
      _dev_timed "dev:dev-run-coverage" dev-run-coverage "$@"
      ;;

    # --- Security -----------------------------------------------------------
    dev-run-audit)
      _dev_timed "dev:dev-run-audit" dev-run-audit "$@"
      ;;
    dev-run-bandit)
      _dev_timed "dev:dev-run-bandit" dev-run-bandit "$@"
      ;;

    # --- Dependencies and toolchain -----------------------------------------
    dev-update-deps)
      _dev_timed "dev:dev-update-deps" dev-update-deps "$@"
      ;;
    dev-update-lock)
      _dev_timed "dev:dev-update-lock" dev-update-lock "$@"
      ;;
    dev-update-precommit)
      _dev_timed "dev:dev-update-precommit" dev-update-precommit "$@"
      ;;
    dev-update-actions)
      _dev_timed "dev:dev-update-actions" dev-update-actions "$@"
      ;;
    dev-update-python)
      _dev_timed "dev:dev-update-python" dev-update-python "$@"
      ;;
    dev-update-terraform)
      _dev_timed "dev:dev-update-terraform" dev-update-terraform "$@"
      ;;
    dev-update-tflint)
      _dev_timed "dev:dev-update-tflint" dev-update-tflint "$@"
      ;;

    # --- Destructive maintenance --------------------------------------------
    dev-clean-py)
      _dev_timed "dev:dev-clean-py" dev-clean-py "$@"
      ;;
    dev-clean-terraform)
      _dev_timed "dev:dev-clean-terraform" dev-clean-terraform "$@"
      ;;
    dev-clean-junk)
      _dev_timed "dev:dev-clean-junk" dev-clean-junk "$@"
      ;;
    dev-clean-all)
      _dev_timed "dev:dev-clean-all" dev-clean-all "$@"
      ;;
    dev-update-all)
      _dev_timed "dev:dev-update-all" dev-update-all "$@"
      ;;

    :) return 0 ;;
    *)
      _dev_error "Unknown command: $command_name"
      return 2
      ;;
  esac
}

# --- Infrastructure tool ownership detection -------------------------------
# Kept local to the dev suite: a suite must not source another suite's private
# helpers to obtain generic behavior.

# Homebrew ownership of one resolved executable. A Homebrew prefix owns the
# files of a formula below <prefix>/Cellar/<formula>/ (and its <prefix>/opt
# link). Apple silicon hosts often keep two installations, /opt/homebrew and
# an Intel /usr/local under Rosetta, so the owner is derived from the resolved
# path itself instead of being assumed to be the first brew on PATH.
#
# REPLY: `path` when the brew on PATH owns it, or `prefix:<prefix>` when
# another installation does; that prefix must contain its own bin/brew.
# Status 1 when no Homebrew installation owns the path.
_dev_brew_owner() {
  local resolved_path="${1:-}"
  local formula="${2:-}"
  REPLY=""
  [[ "$resolved_path" == /* && -n "$formula" && "$formula" != */* ]] \
    || return 1

  if _dev_have_command brew; then
    local path_prefix=""
    local -i prefix_status=0
    path_prefix=$(command brew --prefix 2>/dev/null) || prefix_status=$?
    (( prefix_status == 130 || prefix_status == 143 )) && return "$prefix_status"
    (( prefix_status )) && path_prefix=""
    path_prefix="${path_prefix%%$'\n'*}"
    if [[ "$path_prefix" == /* && "$path_prefix" != *[[:cntrl:]]* ]]; then
      path_prefix="${path_prefix:A}"
      if [[ "$resolved_path" == "$path_prefix/Cellar/$formula/"* \
        || "$resolved_path" == "$path_prefix/opt/$formula/"* ]]; then
        REPLY="path"
        return 0
      fi
    fi
  fi

  local keg_marker="/Cellar/$formula/"
  [[ "$resolved_path" == *"$keg_marker"* ]] || return 1
  local owner_prefix="${resolved_path%%"$keg_marker"*}"
  [[ "$owner_prefix" == /* && -f "$owner_prefix/bin/brew" \
    && -x "$owner_prefix/bin/brew" ]] || return 1
  REPLY="prefix:$owner_prefix"
  return 0
}

# Prints `brew` for the brew on PATH or `brew:<prefix>` for another Homebrew
# installation that owns <resolved-path>; status 1 when none does.
_dev_brew_manager_label() {
  local resolved_path="${1:-}"
  local formula="${2:-}"
  local REPLY=""
  _dev_brew_owner "$resolved_path" "$formula" || return $?
  if [[ "$REPLY" == "path" ]]; then
    print -r -- "brew"
  else
    print -r -- "brew:${REPLY#prefix:}"
  fi
}

_dev_terraform_resolved_path() {
  local REPLY=""
  _dev_external_command terraform || return 1
  print -r -- "${REPLY:P}"
}

_dev_tfenv_resolved_path() {
  local REPLY=""
  _dev_external_command tfenv || return 1
  local resolved_path="${REPLY:P}"
  [[ "${resolved_path:t}" == "tfenv" ]] || return 1
  print -r -- "$resolved_path"
}

_dev_tflint_resolved_path() {
  local REPLY=""
  _dev_external_command tflint || return 1
  print -r -- "${REPLY:P}"
}

_dev_detect_terraform_manager() {
  _dev_have_command terraform || return 1

  local resolved_path=""
  resolved_path=$(_dev_terraform_resolved_path 2>/dev/null)

  # tfenv installs canonical `tfenv` and `terraform` sibling launchers. Bind
  # the claim to that resolved pair rather than the caller-controlled
  # TFENV_ROOT environment variable.
  local tfenv_path=""
  if tfenv_path=$(_dev_tfenv_resolved_path 2>/dev/null) \
    && [[ -n "$resolved_path" \
      && "$resolved_path" == "${tfenv_path:h}/terraform" ]]; then
    print -r -- "tfenv"
    return 0
  fi

  # Status 1 is "not owned"; 130 and 143 from a query stop the inspection.
  local -i query_status=1
  if [[ -n "$resolved_path" ]]; then
    query_status=0
    _dev_brew_manager_label "$resolved_path" terraform || query_status=$?
    (( query_status == 1 )) || return "$query_status"
  fi

  local dpkg_status=""
  query_status=0
  dpkg_status=$(command dpkg-query -W -f='${Status}' terraform 2>/dev/null) \
    || query_status=$?
  (( query_status == 130 || query_status == 143 )) && return "$query_status"
  if (( ! query_status )) && [[ "$dpkg_status" == "install ok installed" ]]; then
    local dpkg_ownership=""
    dpkg_ownership=$(command dpkg-query -S "$resolved_path" 2>/dev/null) \
      || query_status=$?
    (( query_status == 130 || query_status == 143 )) && return "$query_status"
    (( query_status )) && dpkg_ownership=""
    local ownership_line package_field owned_path
    for ownership_line in "${(@f)dpkg_ownership}"; do
      package_field="${ownership_line%%: *}"
      owned_path="${ownership_line#*: }"
      if [[ "$owned_path" == "$resolved_path" \
        && ( "$package_field" == "terraform" \
          || "$package_field" == terraform:* ) ]]; then
        print -r -- "apt"
        return 0
      fi
    done
  fi

  print -r -- "manual"
}

_dev_detect_tflint_manager() {
  _dev_have_command tflint || return 1

  local resolved_path=""
  resolved_path=$(_dev_tflint_resolved_path 2>/dev/null)

  if [[ -n "$resolved_path" ]]; then
    local -i query_status=0
    _dev_brew_manager_label "$resolved_path" tflint || query_status=$?
    (( query_status == 1 )) || return "$query_status"
  fi

  print -r -- "manual"
}

typeset -g _DEV_COMMON_SOURCED=1
typeset -g +x _DEV_COMMON_SOURCED
