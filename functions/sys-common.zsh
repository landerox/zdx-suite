#!/usr/bin/env zsh
# =============================================================================
# System Common: shared UI, safety, privilege, and routing helpers
# =============================================================================
#
# Loaded by sys-menu.zsh before every module under functions/sys/.
# Private helpers only; not a standalone public command.
#

if [[ "${_SYS_COMMON_SOURCED:-}" == 1 ]] \
  && (( ${+functions[_sys_dispatch]} )); then
  typeset -g +x _SYS_COMMON_SOURCED
  return 0 2>/dev/null || exit 0
fi
unset _SYS_COMMON_SOURCED

# --- File descriptors -------------------------------------------------------
# sysopen options for a file that exists: follow no link, do not wait on a FIFO
# and leave no descriptor to a child. Zsh has nonblock since 5.9, so a
# caller checks the file type before it opens the file.
() {
  emulate -L zsh
  typeset -g _SYS_OPEN_OPTIONS=nofollow,cloexec
  [[ "$ZSH_VERSION" != (5.<9->*|<6->.*) ]] || _SYS_OPEN_OPTIONS+=,nonblock
  typeset -g +x _SYS_OPEN_OPTIONS
}

# --- Logging primitives -----------------------------------------------------

_sys_color_enabled() {
  [[ -t 2 && -z "${NO_COLOR:-}" && "${TERM:-}" != "dumb" ]]
}

_sys_header()  {
  if (( ${+functions[_zdx_ui_heading]} )); then
    _zdx_ui_heading "$1"
    return
  fi
  if _sys_color_enabled; then
    printf '\n\033[1;35m════ %s ════\033[0m\n\n' "${(V)1}" >&2
  else
    printf '\n════ %s ════\n\n' "${(V)1}" >&2
  fi
}
_sys_success() {
  if _sys_color_enabled; then
    printf '\033[1;32m✔ %s\033[0m\n' "${(V)1}" >&2
  else
    printf '✔ %s\n' "${(V)1}" >&2
  fi
}
_sys_warn()    {
  if _sys_color_enabled; then
    printf '\033[1;33m⚠ %s\033[0m\n' "${(V)1}" >&2
  else
    printf '⚠ %s\n' "${(V)1}" >&2
  fi
}
_sys_info()    {
  if _sys_color_enabled; then
    printf '\033[0;36m➜ %s\033[0m\n' "${(V)1}" >&2
  else
    printf '➜ %s\n' "${(V)1}" >&2
  fi
}
_sys_error()   {
  if _sys_color_enabled; then
    printf '\033[1;31m✘ %s\033[0m\n' "${(V)1}" >&2
  else
    printf '✘ %s\n' "${(V)1}" >&2
  fi
}
# Map ordinary resource failures to status 1 while preserving interruptions
# from authentication, revalidation and execution.
_sys_action_failure() {
  case "${1:-}" in
    130|143) return "$1" ;;
  esac
  _sys_error "$2"
  return 1
}

# A check or step that does not apply on this host: the skipped glyph and the
# text, dimmed (docs/output-spec.md).
_sys_not_applicable() {
  if _sys_color_enabled; then
    printf '\033[0;90m⊘ %s\033[0m\n' "${(V)1}" >&2
  else
    printf '⊘ %s\n' "${(V)1}" >&2
  fi
}
_sys_dim()     {
  if _sys_color_enabled; then
    printf '\033[0;90m  %s\033[0m\n' "${(V)1}" >&2
  else
    printf '  %s\n' "${(V)1}" >&2
  fi
}
# Key-value line; the core service owns its layout (docs/output-spec.md).
_sys_label()   {
  if (( ${+functions[_zdx_ui_label]} )); then
    _zdx_ui_label "${1-}" "${2-}"
    return
  fi
  local key="${1%:}:"
  if _sys_color_enabled; then
    printf "  \033[1m%-18s\033[0m %s\n" "${(V)key}" "${(V)2}" >&2
  else
    printf "  %-18s %s\n" "${(V)key}" "${(V)2}" >&2
  fi
}
_sys_blank()   { print -u2 -r -- ""; }

# Report sub-heading; the core service owns its layout (docs/output-spec.md).
# Usage: _sys_section [--first] <title>
_sys_section() {
  if (( ${+functions[_zdx_ui_section]} )); then
    _zdx_ui_section "$@"
    return
  fi
  local gap=$'\n'
  if [[ "${1:-}" == --first ]]; then
    gap=""
    shift
  fi
  if _sys_color_enabled; then
    printf '%s\033[1m▸ %s\033[0m\n' "$gap" "${(V)${1:-}}" >&2
  else
    printf '%s▸ %s\n' "$gap" "${(V)${1:-}}" >&2
  fi
}

# Render control characters visibly before including external data in UI.
_sys_display_escape() {
  print -r -- "${(V)1}"
}

# --- Prompts ---------------------------------------------------------------

# Asks one yes/no question through the core _zdx_confirm_prompt, or its
# generated copy below in a shell without the core: 0 yes, 1 no, 2 no
# terminal, 3 picker failure.
_sys_confirm_ask() {
  local -a zcp_options=(--style picker --error _sys_error --capture _sys_fzf_capture)
  # An fzf that ZDX must not run counts as missing here too.
  _sys_tool_available fzf || zcp_options=(--style line --error _sys_error)
  if (( ${+functions[_zdx_confirm_prompt]} )); then
    _zdx_confirm_prompt "${zcp_options[@]}" -- "$@"
  else
    _sys_confirm_prompt "${zcp_options[@]}" -- "$@"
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
# Usage: _sys_confirm_prompt --style picker|line|key --error FUNCTION \
#          [--capture FUNCTION] [--available FUNCTION] -- PROMPT
_sys_confirm_prompt() {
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

# 0 confirms, 1 declines, 2 reports an unavailable or failed confirmation;
# returned line/key interruptions retain 130 and 143. Picker Esc is already 1.
_sys_confirm() {
  local -i ask_rc=0
  _sys_confirm_ask "${1:-Proceed?}" || ask_rc=$?
  case "$ask_rc" in
    0|1|130|143) return "$ask_rc" ;;
    2)
      _sys_error "Interactive confirmation requires a terminal; use the documented --yes flag."
      return 2
      ;;
    *) return 2 ;;
  esac
}

# --- Time and string helpers -----------------------------------------------

_sys_timed() {
  local label="$1"
  shift

  # Help describes the command without running the operation.
  if (( $# == 2 )) && [[ "$2" == -h || "$2" == --help ]]; then
    "$@"
  elif typeset -f _timed &>/dev/null; then
    _timed "$label" "$@"
  else
    "$@"
  fi
}

# REPLY lists PIDs, parents, groups and start times with an absolute two-second
# deadline. The wait goes in short slices and the remaining time is measured
# again after every wakeup, so neither a stalled ps nor signals that interrupt
# the read can stretch it. A listing that is not complete by then is
# abandoned: the descriptor is closed and its ps, whose PID this shell may no
# longer own, is never signaled. Status 1 without a complete listing, which
# includes a shell without zsh/system.
_sys_timeout_ps_listing() {
  emulate -L zsh
  unsetopt force_float
  REPLY=""
  zmodload -F zsh/system b:sysread 2>/dev/null || return 1
  zmodload -F zsh/datetime p:EPOCHREALTIME 2>/dev/null || return 1
  local -i listing_fd=-1 read_rc=4 reads=0
  local -F deadline=$(( EPOCHREALTIME + 2 )) slice=0
  local chunk="" listing=""
  {
    { exec {listing_fd}< <(export LC_ALL=C; exec command ps -Ao pid=,ppid=,pgid=,lstart= 2>/dev/null) } \
      2>/dev/null || return 1
    while (( ++reads <= 4096 )); do
      slice=$(( deadline - EPOCHREALTIME ))
      if (( slice <= 0 )); then
        read_rc=4
        break
      fi
      (( slice > 0.05 )) && slice=0.05
      sysread -i "$listing_fd" -t "$slice" chunk
      read_rc=$?
      # 4: nothing within this slice, or an interrupted wait; 5: end of file.
      if (( read_rc == 0 )); then
        listing+="$chunk"
      elif (( read_rc != 4 )); then
        break
      fi
    done
  } always {
    # Closed on every path, an interrupt included.
    (( listing_fd < 0 )) || exec {listing_fd}<&-
  }
  (( read_rc == 5 )) || return 1
  REPLY="$listing"
}

# Sets reply to the direct process and every descendant visible in a portable
# pid/ppid listing. The direct PID remains available without a listing.
_sys_timeout_tree_pids() {
  emulate -L zsh
  local root_pid="${1-}" phase="${2-}" IFS=$' \t'
  [[ "$root_pid" == <2-> ]] || return 2
  reply=("$root_pid")
  local REPLY="" process_line="" process_pid="" parent_pid=""
  local -a fields=()
  local -A parents=() identities=() selected=()
  if ! _sys_timeout_ps_listing; then
    [[ "$phase" == KILL ]] && (( stop_requested )) && reply=()
    return 0
  fi
  for process_line in "${(@f)REPLY}"; do
    fields=(${=process_line})
    (( ${#fields} == 8 )) || continue
    process_pid="$fields[1]"
    parent_pid="$fields[2]"
    [[ "$process_pid" == <2-> && "$parent_pid" == <-> && "$fields[3]" == <-> ]] || continue
    parents[$process_pid]="$parent_pid"
    identities[$process_pid]="${(j: :)fields[3,-1]}"
  done

  # A reparented child is still part of this operation only if both its
  # process group and start time match the first snapshot. A released root
  # is never targeted again, even if another process now has the same PID.
  if [[ "$phase" == KILL ]]; then
    for process_pid in "${(@k)_sys_timeout_descendants}"; do
      [[ "${identities[$process_pid]-}" == "$_sys_timeout_descendants[$process_pid]" ]] \
        && selected[$process_pid]=1
    done
    (( stop_requested )) && reply=()
  fi
  (( ${#reply} )) && selected[$root_pid]=1

  local -i changed=1 pass=0
  while (( changed && ++pass <= 64 )); do
    changed=0
    for process_pid in "${(@k)parents}"; do
      parent_pid="$parents[$process_pid]"
      if (( ${+selected[$parent_pid]} && ! ${+selected[$process_pid]} )); then
        selected[$process_pid]=1
        changed=1
      fi
    done
  done
  if [[ "$phase" == TERM ]] && (( ${+_sys_timeout_descendants} )); then
    for process_pid in "${(@k)selected}"; do
      [[ "$process_pid" == "$root_pid" ]] && continue
      _sys_timeout_descendants[$process_pid]="$identities[$process_pid]"
    done
  fi
  reply=("${(@k)selected}")
}

# Private: send one signal to a process and its visible descendants.
_sys_timeout_signal_tree() {
  emulate -L zsh
  local root_pid="${1-}" signal_name="${2-}"
  local -a reply=()
  _sys_timeout_tree_pids "$root_pid" "$signal_name" || return 1
  (( ${#reply} == 0 )) \
    || builtin kill "-$signal_name" "${reply[@]}" 2>/dev/null || :
  return 0
}

# The caller and the watchdog each append their own token to the marker once,
# and the first token settles the deadline: the caller cancelled it, or the
# watchdog fired it. Status 0 when <token> is first, 1 when the other side's
# token is, and 2 when the recorded marker is unusable. The expected identity
# is device:inode:mode:uid:nlink, captured before either claimant starts. Only
# a caller token cancels the deadline: with an unusable marker, as on a full
# disk, the watchdog still fires.
_sys_timeout_claim() {
  emulate -L zsh
  unsetopt force_float
  local marker="${1-}" token="${2-}" identity="${3-}"
  local first="" content="" payload="${token}"$'\n'
  local -i write_fd=-1 read_fd=-1 claim_fd=-1 written=0
  local -A marker_state=() fd_state=()
  [[ "$marker" == /* && -n "$identity" \
    && ( "$token" == caller || "$token" == watchdog ) ]] || return 2
  zmodload -F zsh/stat b:zstat 2>/dev/null || return 2
  zmodload -F zsh/system b:sysopen b:sysread b:syswrite 2>/dev/null || return 2
  zstat -LH marker_state -- "$marker" 2>/dev/null || return 2
  if (( (marker_state[mode] & 8#170000) != 8#100000 \
      || (marker_state[mode] & 8#777) != 8#600 \
      || marker_state[uid] != EUID || marker_state[nlink] != 1 \
      || marker_state[size] > 16 )) \
    || [[ "${marker_state[device]}:${marker_state[inode]}:${marker_state[mode]}:${marker_state[uid]}:${marker_state[nlink]}" \
      != "$identity" ]]; then
    return 2
  fi
  {
    sysopen -w -a -o "$_SYS_OPEN_OPTIONS" -u write_fd \
      -- "$marker" 2>/dev/null || return 2
    sysopen -r -o "$_SYS_OPEN_OPTIONS" -u read_fd \
      -- "$marker" 2>/dev/null || return 2
    for claim_fd in "$write_fd" "$read_fd"; do
      fd_state=()
      zstat -H fd_state -f "$(( claim_fd ))" 2>/dev/null || return 2
      [[ "${fd_state[device]}:${fd_state[inode]}:${fd_state[mode]}:${fd_state[uid]}:${fd_state[nlink]}" \
        == "$identity" ]] && (( fd_state[size] <= 16 )) || return 2
    done
    # One short append preserves the first-token arbitration between the
    # caller and watchdog; a partial/error write cannot become a valid claim.
    syswrite -c written -o "$(( write_fd ))" "$payload" 2>/dev/null || return 2
    (( written == ${#payload} )) || return 2
    sysread -i "$(( read_fd ))" -s 17 content 2>/dev/null || return 2
    [[ "$content" == *$'\n'* ]] && (( ${#content} <= 16 )) || return 2
    first="${content%%$'\n'*}"
    [[ "$first" == caller || "$first" == watchdog ]] || return 2
    marker_state=()
    zstat -LH marker_state -- "$marker" 2>/dev/null || return 2
    [[ "${marker_state[device]}:${marker_state[inode]}:${marker_state[mode]}:${marker_state[uid]}:${marker_state[nlink]}" \
      == "$identity" ]] || return 2
    [[ "$first" == "$token" ]] || return 1
    return 0
  } always {
    (( write_fd >= 0 )) && { exec {write_fd}>&- } 2>/dev/null
    (( read_fd >= 0 )) && { exec {read_fd}<&- } 2>/dev/null
  }
}

# Private: remove the marker while it is still the recorded object. A watchdog
# that could not claim it does so before its first signal, so that a later
# caller token cannot turn an expired command into one that finished in time.
_sys_timeout_discard() {
  emulate -L zsh
  local marker="${1-}" identity="${2-}"
  local -A marker_state=()
  zstat -LH marker_state -- "$marker" 2>/dev/null || return 0
  [[ "${marker_state[device]}:${marker_state[inode]}:${marker_state[mode]}:${marker_state[uid]}:${marker_state[nlink]}" \
    == "$identity" ]] || return 0
  command rm -f -- "$marker" 2>/dev/null || :
}

# Status 0 while <pid> is a running or stopped job of this shell. Zsh drops a
# job, or marks it done, only once it has reaped the process, so a PID that
# passes is still this shell's own to signal. Without zsh/parameter every PID
# passes.
_sys_timeout_job_running() {
  emulate -L zsh
  local pid="${1-}" job=""
  [[ "$pid" == <1-> ]] || return 1
  zmodload -F zsh/parameter p:jobstates 2>/dev/null || return 0
  for job in "${(@k)jobstates}"; do
    [[ "${jobstates[$job]}" == *":${pid}="(running|suspended)* ]] && return 0
  done
  return 1
}

# Watchdog subshell only: wait at most a minute for the caller to stop the
# watchdog, so that the caller's signal finds it. The wait ends early once the
# caller is gone, that is, once <caller-pid>, read by the caller before the
# fork, is no longer the parent.
_sys_timeout_linger() {
  emulate -L zsh
  setopt TRAPS_ASYNC
  local caller_pid="${1-}"
  local -i slice=0
  while (( slice++ < 60 )); do
    if [[ "$caller_pid" == <1-> && -n "${sysparams[ppid]-}" ]]; then
      [[ "${sysparams[ppid]}" == "$caller_pid" ]] || return 0
    fi
    if zmodload zsh/zselect 2>/dev/null; then
      zselect -t 100 2>/dev/null || :
    else
      command sleep 1
    fi
  done
  return 0
}

# The core _zdx_run_with_timeout owns the portable implementation and its
# status contract (124 on timeout, 2 for invalid arguments). This body remains
# the fallback when the System suite is sourced without the core runtime.
# Its watchdog requires secure marker builtins from zsh/system before launch.
_sys_run_with_timeout() {
  if (( ${+functions[_zdx_run_with_timeout]} )); then
    _zdx_run_with_timeout "$@"
    return
  fi

  local seconds="${1-}"
  [[ -n "$seconds" && "$seconds" != *[^0-9]* && ${#seconds} -le 6 ]] \
    || return 2
  shift
  (( $# > 0 )) || return 2

  if (( seconds == 0 )); then
    "$@"
  elif (( ! ${+functions[$1]} && ! ${+builtins[$1]} )) \
    && whence -p -- timeout &>/dev/null; then
    # GNU coreutils and current BusyBox both support -k. Avoid capability
    # probes such as `timeout --help`: the probe itself could block forever.
    command timeout -k 2s "${seconds}s" "$@"
  elif (( ! ${+functions[$1]} && ! ${+builtins[$1]} )) \
    && whence -p -- gtimeout &>/dev/null; then
    command gtimeout -k 2s "${seconds}s" "$@"
  else
    setopt LOCAL_OPTIONS NO_MONITOR
    local -i start_failure=1
    [[ "${_zdx_timeout_start_failure-}" == 125 ]] && start_failure=125
    # The marker's first token decides whether the watchdog signals, so it
    # lives only below a validated temporary root, as the core's does.
    local REPLY="" timeout_parent="" timeout_marker="" timeout_marker_id=""
    _sys_temp_parent_safe "${TMPDIR:-/tmp}" || {
      _sys_error \
        "TMPDIR must be an owner-private or root-owned sticky directory for bounded commands."
      return $start_failure
    }
    timeout_parent="$REPLY"
    zmodload -F zsh/system b:sysopen b:sysread b:syswrite 2>/dev/null || return $start_failure
    timeout_marker=$(umask 077; command mktemp \
      "${timeout_parent%/}/zdx-timeout.XXXXXX" 2>/dev/null) || return $start_failure
    [[ "${timeout_marker:h}" == "$timeout_parent" && -f "$timeout_marker" \
      && ! -L "$timeout_marker" ]] || return $start_failure
    local -A timeout_marker_state=()
    zstat -LH timeout_marker_state -- "$timeout_marker" 2>/dev/null || return $start_failure
    (( (timeout_marker_state[mode] & 8#170000) == 8#100000 \
      && (timeout_marker_state[mode] & 8#777) == 8#600 \
      && timeout_marker_state[uid] == EUID \
      && timeout_marker_state[nlink] == 1 && timeout_marker_state[size] == 0 )) \
      || return $start_failure
    timeout_marker_id="${timeout_marker_state[device]}:${timeout_marker_state[inode]}:${timeout_marker_state[mode]}:${timeout_marker_state[uid]}:${timeout_marker_state[nlink]}"
    local _sys_timeout_ticks=""
    () {
      emulate -L zsh
      unsetopt force_float
      _sys_timeout_ticks="$(( seconds * 100 ))"
    }
    # The command keeps the caller's options, so with ERR_EXIT every expected
    # failure below needs its own guard.
    local -i command_pid watchdog_pid command_rc=0 timed_out=0 claim_rc=0
    local -i watchdog_rc=0
    local caller_pid=""
    zmodload -F zsh/system p:sysparams 2>/dev/null \
      && caller_pid="${sysparams[pid]}"

    "$@" &
    command_pid=$!
    # The marker decides whether the caller cancelled or the watchdog fired.
    # After expiry the caller's TERM retires the root PID, but a surviving
    # descendant still gets a full grace period and a fresh identity check.
    (
      local -i in_pass=0 stop_requested=0 watchdog_claim=0
      emulate -L zsh
      unsetopt force_float err_exit err_return
      local -A _sys_timeout_descendants=()
      setopt TRAPS_ASYNC
      # Until it fires, TERM ends the watchdog, whatever the caller does with it.
      trap - TERM
      if zmodload zsh/zselect 2>/dev/null; then
        zselect -t "$_sys_timeout_ticks" 2>/dev/null || :
      else
        command sleep "$seconds"
      fi
      trap 'if (( in_pass )); then stop_requested=1; else exit 0; fi' TERM
      in_pass=1
      _sys_timeout_claim "$timeout_marker" watchdog "$timeout_marker_id" \
        || watchdog_claim=$?
      (( watchdog_claim != 2 )) \
        || _sys_timeout_discard "$timeout_marker" "$timeout_marker_id"
      if (( watchdog_claim != 1 )); then
        _sys_timeout_signal_tree "$command_pid" TERM
        (( stop_requested && ! ${#_sys_timeout_descendants} )) && exit 0
        if zmodload zsh/zselect 2>/dev/null \
          && zmodload -F zsh/datetime p:EPOCHREALTIME 2>/dev/null; then
          local -F grace=$(( EPOCHREALTIME + 1 ))
          local -i ticks=100
          while (( ticks > 0 )); do
            zselect -t "$ticks" 2>/dev/null || :
            (( stop_requested && ! ${#_sys_timeout_descendants} )) && break
            ticks=$(( (grace - EPOCHREALTIME) * 100 ))
          done
        else
          command sleep 1
        fi
        (( stop_requested && ! ${#_sys_timeout_descendants} )) && exit 0
        _sys_timeout_signal_tree "$command_pid" KILL
      fi
      in_pass=0
      (( stop_requested )) && exit 0
      _sys_timeout_linger "$caller_pid"
    ) &
    watchdog_pid=$!

    {
      wait "$command_pid" 2>/dev/null || command_rc=$?
    } always {
      _sys_timeout_claim "$timeout_marker" caller "$timeout_marker_id" || claim_rc=$?
      # Only a job this shell has not reaped is signaled.
      if _sys_timeout_job_running "$watchdog_pid"; then
        if (( claim_rc == 0 )); then
          # Cancelled: the watchdog signals nothing.
          builtin kill -KILL "$watchdog_pid" 2>/dev/null || :
        else
          # A fired watchdog must finish checking the other tree members.
          builtin kill -TERM "$watchdog_pid" 2>/dev/null || :
        fi
      fi
      wait "$watchdog_pid" 2>/dev/null || watchdog_rc=$?
      # An unusable marker recorded nothing. The watchdog exits with 0 only after
      # it fires; TERM ends one that still sleeps.
      (( claim_rc == 1 || ( claim_rc == 2 && watchdog_rc == 0 ) )) && timed_out=1
      if _sys_timeout_job_running "$command_pid"; then
        _sys_timeout_signal_tree "$command_pid" TERM || :
        wait "$command_pid" 2>/dev/null || :
      fi
      _sys_timeout_discard "$timeout_marker" "$timeout_marker_id"
    }

    (( timed_out )) && return 124
    return $command_rc
  fi
}

# Private: REPLY is everything read from stdin, held in memory until the writer
# closes it. Status 1 beyond <max-bytes>, or 124 after <seconds> while a
# descendant of the finished command still holds the pipe open.
_sys_read_bounded() {
  emulate -L zsh
  unsetopt force_float
  local -F deadline=$(( EPOCHREALTIME + $1 )) remaining=0
  local -i max_bytes=$2 count=0 total=0 rc=0
  local chunk="" payload=""
  REPLY=""
  while true; do
    remaining=$(( deadline - EPOCHREALTIME ))
    (( remaining > 0 )) || return 124
    rc=0
    sysread -t "$remaining" -s 65536 -c count chunk 2>/dev/null || rc=$?
    case "$rc" in
      0)
        (( (total += count) <= max_bytes )) || return 1
        payload+="$chunk"
        ;;
      4) continue ;;
      5) REPLY="$payload"; return 0 ;;
      *) return 1 ;;
    esac
  done
}

# stdout: command output only when it completes within both configured bounds.
# Its timeout or interruption status comes before the byte limit, and the output
# needs no temporary file. The command reads the caller's stdin; an observation
# that expects no input closes it at the call.
# --merge-stderr also captures the command's stderr within the same bound, for
# tools such as softwareupdate that report their result on stderr.
# --any-status keeps the output of a command that fails, for package managers
# whose status reports a result. Output above the limit then returns 125.
# Usage: _sys_run_bounded_probe [--merge-stderr] [--any-status] \
#          <seconds> <max-bytes> <cmd...>
_sys_run_bounded_probe() {
  local -i merge_stderr=0 any_status=0
  while [[ "${1:-}" == --* ]]; do
    case "$1" in
      --merge-stderr) merge_stderr=1 ;;
      --any-status) any_status=1 ;;
      *) return 2 ;;
    esac
    shift
  done
  local seconds="${1:-0}"
  local max_bytes="${2:-0}"
  shift 2
  [[ "$seconds" == <-> && ${#seconds} -le 6 \
    && "$max_bytes" == <-> && ${#max_bytes} -le 9 ]] || return 2
  (( seconds > 0 && max_bytes > 0 && max_bytes <= 134217728 )) || return 2
  # Status 1 can be a result of the program with --any-status, so a failure of
  # the observation itself is then 125, the status timeout has for its own.
  local -i probe_failure=$(( any_status ? 125 : 1 ))
  local -i _zdx_timeout_start_failure=$probe_failure
  zmodload -F zsh/system b:sysread 2>/dev/null \
    && zmodload -F zsh/datetime p:EPOCHREALTIME 2>/dev/null \
    || return $probe_failure

  local REPLY=""
  # pipestatus is read inside each branch: after fi it describes the if. The
  # reader is the last stage, so it sets REPLY in this shell. It outlasts the
  # deadline by the two seconds a timeout backend needs to send KILL.
  local -a probe_status=()
  if (( merge_stderr )); then
    _sys_pipe_producer _sys_run_with_timeout "$seconds" "$@" 2>&1 \
      | _sys_read_bounded "$(( seconds + 2 ))" "$max_bytes"
    probe_status=("${pipestatus[@]}")
  else
    _sys_pipe_producer _sys_run_with_timeout "$seconds" "$@" \
      | _sys_read_bounded "$(( seconds + 2 ))" "$max_bytes"
    probe_status=("${pipestatus[@]}")
  fi
  (( ${#probe_status} == 2 )) || return $probe_failure
  # Undo the stand-ins of _sys_pipe_producer.
  case "${probe_status[1]}" in
    194) return 130 ;;
    195) probe_status[1]=131 ;;
    124|143) return "${probe_status[1]}" ;;
  esac
  if (( probe_status[2] )); then
    (( probe_status[2] == 1 )) && return $probe_failure
    return "${probe_status[2]}"
  fi
  (( any_status || probe_status[1] == 0 )) && print -rn -- "$REPLY"
  return "${probe_status[1]}"
}

_sys_resolve_privilege_prefix() {
  reply=()
  if (( EUID == 0 )) || _sys_has_capability "privilege:direct"; then
    return 0
  fi
  if _sys_has_capability "privilege:sudo" && command -v 'sudo' &>/dev/null; then
    reply=("sudo")
    case "${_SYS_PRIVILEGE_NONINTERACTIVE:-0}" in
      0) ;;
      1) reply+=(-n) ;;
      *)
        _sys_error "Invalid private privilege mode."
        return 2
        ;;
    esac
    return 0
  fi
  _sys_error "No supported privilege path is available."
  return 1
}

_sys_repeat_char() {
  local char="${1:--}" count="${2:-0}" out=""
  while (( count > 0 )); do
    out+="$char"
    count=$((count - 1))
  done
  print -r -- "$out"
}

# A late lazy-load failure can remove the suite guards but cannot unset
# read-only parameters. Reuse only the exact constants from a prior load.
# Mutable values inherited from the environment are always discarded.
# Usage: _sys_define_constant <scalar|array> <name> <value>...
_sys_define_constant() {
  emulate -L zsh
  local kind="$1" name="$2" value
  shift 2
  [[ "$name" == _SYS_* && "$name" != *[^A-Z0-9_]* ]] || return 2
  [[ "$kind" == array || ( "$kind" == scalar && $# == 1 ) ]] || return 2
  if [[ "${parameters[$name]-}" == *readonly* ]]; then
    [[ "${parameters[$name]}" == "$kind-readonly" ]] || return 1
    local -a values=("${(@P)name}")
    (( ${#values} == $# )) || return 1
    local -i index=1
    for value in "$@"; do
      [[ "${values[index]}" == "$value" ]] || return 1
      (( ++index ))
    done
    return 0
  fi
  unset "$name" || return 1
  if [[ "$kind" == scalar ]]; then
    typeset -gr "$name=$1"
  else
    typeset -ga "$name" && set -A "$name" "$@" && typeset -gr "$name"
  fi
}

_sys_define_constant scalar _SYS_MAX_INTEGER 9223372036854775807 || return 1

# Normalizes an unsigned decimal into REPLY without entering arithmetic until
# its value is proven to fit the configured maximum.
_sys_normalize_uint() {
  local LC_ALL=C
  local value="${1:-}"
  local maximum="${2:-$_SYS_MAX_INTEGER}"
  [[ "$value" == <-> && "$maximum" == <-> ]] || return 2
  while [[ ${#value} -gt 1 && "$value" == 0* ]]; do
    value="${value#0}"
  done
  if (( ${#value} > ${#maximum} )) \
    || { (( ${#value} == ${#maximum} )) && [[ "$value" > "$maximum" ]]; }; then
    return 2
  fi
  REPLY="$value"
}

# --- Command output services -------------------------------------------------
# docs/output-spec.md owns the vocabulary and rendering. Each wrapper checks
# the core service at call time and keeps a plain fallback, so a standalone
# source of this suite still works without functions.zsh.

# REPLY: "<count> <noun>". Usage: _sys_count_noun <count> <singular> [plural]
_sys_count_noun() {
  if (( ${+functions[_zdx_count_noun]} )); then
    _zdx_count_noun "$@"
    return
  fi
  local count="${1:-}" singular="${2:-}" plural="${3:-${2:-}s}"
  [[ "$count" == <-> && -n "$singular" ]] || return 2
  if (( count == 1 )); then REPLY="1 $singular"; else REPLY="$count $plural"; fi
}

# REPLY: one display duration. Usage: _sys_duration_label <seconds>
_sys_duration_label() {
  if (( ${+functions[_zdx_format_duration]} )); then
    _zdx_format_duration "${1:-0}"
    return
  fi
  local -i seconds="${${1:-0}%%.*}"
  REPLY="${seconds}s"
}

# Aligned columns from TAB-separated rows; plain lines when a row is rejected.
# Usage: _sys_table [--outcome-column N] <header-tsv> [row-tsv...]
_sys_table() {
  if (( ${+functions[_zdx_ui_table]} )); then
    _zdx_ui_table "$@" && return 0
  fi
  [[ "${1:-}" == --outcome-column ]] && shift 2
  local table_row
  for table_row in "$@"; do
    _sys_dim "${table_row//$'\t'/  }"
  done
}

# Usage: _sys_step_banner <index> <total> <label>
_sys_step_banner() {
  if (( ${+functions[_zdx_ui_step_banner]} )); then
    _zdx_ui_step_banner "$@"
    return
  fi
  [[ "${1:-}" == --first ]] && shift
  _sys_info "Step ${1:-?}/${2:-?}: ${3:-}"
}

# Usage: _sys_step_result <index> <total> <label> <outcome> <detail> <seconds>
_sys_step_result() {
  if (( ${+functions[_zdx_ui_step_result]} )); then
    _zdx_ui_step_result "$@"
    return
  fi
  local REPLY
  _sys_duration_label "${6:-0}"
  _sys_dim "${3:-}: ${4:-done}${5:+ — $5} ($REPLY)"
}

# >>> zdx-primitive catch-interrupt
# Runs one command in the current shell. Ctrl-C ends that command at once, as
# anywhere in Zsh, and gives it status 130 instead of ending its callers too.
# Only a return from the always block resets the loop breaks that come with the
# signal, and its status is ignored, so a variable carries the interruption.
_sys_catch_interrupt() {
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
# Usage: _sys_pipe_producer <command> [arguments...] | <function>
_sys_pipe_producer() {
  local -i zpp_rc=0
  "$@" || zpp_rc=$?
  (( zpp_rc != 130 && zpp_rc != 131 )) || (( zpp_rc += 64 ))
  return $zpp_rc
}
# <<< zdx-primitive pipe-producer

# Runs one step in the current shell; reply=(outcome detail seconds). It never
# redirects the step's input or output.
_sys_step_exec() {
  if (( ${+functions[_zdx_step_exec]} )); then
    _zdx_step_exec "$@"
    return
  fi
  local -i _sys_step_started=$SECONDS _sys_step_rc=0
  local -i _SYS_STEP_DEPTH=$(( ${_SYS_STEP_DEPTH:-0} + 1 ))
  _sys_catch_interrupt "$@" || _sys_step_rc=$?
  local _sys_step_outcome=done
  case $_sys_step_rc in
    0) ;;
    124) _sys_step_outcome=timed-out ;;
    130|143) _sys_step_outcome=interrupted ;;
    *) _sys_step_outcome=failed ;;
  esac
  reply=("$_sys_step_outcome" "" "$(( SECONDS - _sys_step_started ))")
  return $_sys_step_rc
}

# Records a terminal outcome for an enclosing aggregate step, or prints the
# standalone message when there is none. Failure paths normally pass no
# message because the step already printed its diagnostics.
# Usage: _sys_report_result <outcome> <detail> [standalone-message]
_sys_report_result() {
  local outcome="${1:-}" detail="${2:-}" message="${3:-}"
  if (( ${+functions[_zdx_step_report]} )); then
    local -i report_rc=0
    _zdx_step_report "$outcome" "$detail" || report_rc=$?
    (( report_rc == 0 )) && return 0
    (( report_rc == 1 )) || return 2
  fi
  [[ -n "$message" ]] || return 0
  case "$outcome" in
    updated|current|done|passed) _sys_success "$message" ;;
    failed|blocked|interrupted|timed-out) _sys_error "$message" ;;
    *) _sys_info "$message" ;;
  esac
}

# True when the active step slot in this shell already holds a report.
_sys_step_reported() {
  (( ${+functions[_zdx_step_reported]} )) && _zdx_step_reported
}

# True inside an aggregate step, through the core slot or the standalone
# _sys_step_exec fallback.
_sys_step_active() {
  if (( ${+functions[_zdx_step_active]} )); then
    _zdx_step_active
    return
  fi
  (( ${_SYS_STEP_DEPTH:-0} > 0 ))
}

# One contract for a platform-specific command whose capability is absent on
# this host, such as update-apt on macOS (docs/sys-menu.md): inside an
# aggregate step it reports "skipped: not applicable (<reason>)" and returns 0;
# run directly it names the reason and returns 1, because the command's
# runtime precondition is unmet.
# Usage: _sys_report_not_applicable <command> <reason>
_sys_report_not_applicable() {
  local command_name="${1:-}" reason="${2:-}"
  [[ -n "$command_name" && -n "$reason" ]] || return 2
  if _sys_step_active; then
    _sys_report_result skipped "not applicable ($reason)" \
      "$command_name skipped: not applicable ($reason)."
    return 0
  fi
  _sys_error "$command_name is not applicable on this host: $reason."
  return 1
}

# Prints a dim detail line only when ZDX_VERBOSE=1.
_sys_verbose_dim() {
  [[ "${ZDX_VERBOSE:-0}" == 1 ]] || return 0
  _sys_dim "${1:-}"
}

# Renders an aggregate summary from "label<TAB>outcome<TAB>seconds<TAB>detail"
# records through the core service; seconds may be empty. A nested aggregate
# prints no table (docs/output-spec.md).
# Usage: _sys_print_step_summary <title> <record>...
_sys_print_step_summary() {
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
      _sys_duration_label "${fields[3]}"
      time_label="$REPLY"
    fi
    rows+=("${fields[1]:-}"$'\t'"${fields[2]:-done}"$'\t'"$time_label"$'\t'"${fields[4]:-}")
  done
  _sys_header "$title"
  _sys_table --outcome-column 2 $'Step\tResult\tTime\tDetail' "${rows[@]}"
}

# --- JSON output ---------------------------------------------------------------
# A read-only command given --json prints exactly one JSON object and a newline
# on stdout, never prompts, and keeps warnings and errors on stderr. Documents
# are built only by jq from --arg values, never by concatenating data into
# JSON text. Scalars travel as strings, and the jq definitions below map an
# empty string to null; lists travel as newline-separated rows of TAB-separated
# fields that the caller has proven free of control characters. num is applied
# only to values already validated as decimal numbers.

_sys_define_constant scalar _SYS_JSON_DEFS 'def str: if . == "" then null else . end;
def num: if . == "" then null else tonumber end;
def flag: if . == "true" then true elif . == "false" then false else null end;
def lines: if . == "" then [] else split("\n") end;
def rows: lines | map(split("\t"));
' || return 1

# Status 0 when jq is usable; otherwise names the missing capability on
# stderr and returns 1.
_sys_json_require() {
  _sys_tool_available jq && return 0
  _sys_error "--json requires jq; install it with your package manager."
  return 1
}

# Runs jq without input and prints one compact JSON value.
# Usage: _sys_jq <jq arguments...> <program>
_sys_jq() {
  command jq -cMn "$@"
}

# REPLY: the validated SYS_COMMAND_CAPTURE_MAX_BYTES limit.
_sys_capture_max_bytes() {
  emulate -L zsh
  local MATCH MBEGIN MEND
  local -a match=() mbegin=() mend=()
  local max_capture_bytes="${SYS_COMMAND_CAPTURE_MAX_BYTES:-262144}"
  if [[ ! "$max_capture_bytes" =~ '^[0-9]{4,8}$' ]] \
    || (( 10#$max_capture_bytes < 4096 \
      || 10#$max_capture_bytes > 16777216 )); then
    _sys_error "SYS_COMMAND_CAPTURE_MAX_BYTES must be between 4096 and 16777216."
    return 2
  fi
  REPLY="$(( 10#$max_capture_bytes ))"
}

# With _zdx_run_captured available, runs "$@" with closed stdin and privately
# captured output. Only failure replays a bounded, escaped, credential-redacted
# tail; ZDX_VERBOSE=1 streams live instead. Without that service, runs in a
# subshell with closed stdin and streams raw child stdout and stderr to UI
# stderr, even without ZDX_VERBOSE=1: no bound, escaping, or redaction applies.
# Capture-limit validation still runs but does not bound this fallback.
# <display> names the readable command announced before execution, never an
# internal identifier. Returns the command's status when executed.
# Usage: _sys_run_logged <display> <cmd> [args...]
_sys_run_logged() {
  local display="${1:-}" REPLY
  shift
  [[ -n "$display" ]] && (( $# > 0 )) || return 2
  _sys_capture_max_bytes || return 2
  if (( ${+functions[_zdx_run_captured]} )); then
    _zdx_run_captured "$display" "$REPLY" 80 "$@"
    return
  fi
  # Standalone fallback without the core: announce and stream the command.
  _sys_dim "\$ $display"
  ( "$@" ) </dev/null >&2
}

# With _zdx_run_captured_here available, uses its current-shell capture with
# closed stdin; only output read back is bounded. Default failure replay is
# escaped and credential-redacted; ZDX_VERBOSE=1 streams live instead. Use it
# only for commands with small output. Without that service, runs in the
# current shell with closed stdin and streams raw child stdout and stderr to
# UI stderr, even without ZDX_VERBOSE=1. No bound, escaping, or redaction
# applies; capture-limit validation still runs but does not bound this fallback.
# A shell function such as nvm can change the current shell. Returns the
# command's status when executed.
# Usage: _sys_run_logged_here <display> <cmd> [args...]
_sys_run_logged_here() {
  local display="${1:-}" REPLY
  shift
  [[ -n "$display" ]] && (( $# > 0 )) || return 2
  _sys_capture_max_bytes || return 2
  if (( ${+functions[_zdx_run_captured_here]} )); then
    _zdx_run_captured_here "$display" "$REPLY" 80 "$@"
    return
  fi
  _sys_dim "\$ $display"
  "$@" </dev/null >&2
}

# Keep Homebrew's detached analytics transport out of suite-owned probes and
# mutations, avoiding unnecessary telemetry. Package managers arbitrate their
# own locks: no System workflow infers a lock from a process name or argv.
# ZDX also disables Homebrew's curl-layer retries. Homebrew may retain separate
# version-specific download-queue behavior outside that public setting.
# HOMEBREW_NO_ENV_HINTS=1 removes only Homebrew's "Hide these hints" advice;
# its normal output stays visible. The program is the one _sys_tool_program
# accepts; its status is returned when there is none.
_sys_brew() {
  local REPLY
  local -a reply=()
  _sys_tool_program brew || return $?
  command env HOMEBREW_CURL_RETRIES=0 HOMEBREW_NO_ANALYTICS=1 \
    HOMEBREW_NO_ENV_HINTS=1 "$REPLY" "$@"
}

# Advisory binary dependencies used only to annotate menu rows. Public
# commands own the authoritative dependency and capability checks after
# parsing, so a missing tool is reported by the command itself.
_sys_cmd_deps() {
  case "$1" in
    update-apt)         print -r -- "apt-get" ;;
    update-brew)        print -r -- "brew" ;;
    update-gcloud)      print -r -- "gcloud" ;;
    update-awscli)      print -r -- "aws" ;;
    update-starship)    print -r -- "starship" ;;
    update-fzf)         print -r -- "fzf" ;;
    update-omz)         print -r -- "git" ;;
    update-zsh-plugins) print -r -- "git" ;;
    update-uv-system)   print -r -- "uv" ;;
    update-pipx)        print -r -- "pipx" ;;
    update-rust)        print -r -- "rustup" ;;
    sys-processes)      print -r -- "ps" ;;
    *)                  print -r -- "" ;;
  esac
}

# True when other users cannot write the executable. zstat follows its links.
_sys_tool_program_safe() {
  emulate -L zsh
  local program="${1:-}"
  [[ "$program" == /* && "$program" != *[[:cntrl:]]* ]] || return 1
  zmodload -F zsh/stat b:zstat 2>/dev/null || return 1
  local -A program_state=()
  zstat -H program_state -- "$program" 2>/dev/null \
    && (( (program_state[mode] & 8#2) == 0 ))
}

# True when <path> cannot be found but may exist: a symbolic link on the way
# to it leads to nothing that can be reached, or its nearest existing parent
# is a directory that cannot be searched. A path that is absent holds nothing;
# one that is hidden may hold what a removal would have to respect.
# Usage: _sys_path_hidden <path>
_sys_path_hidden() {
  local parent="${1:-}"
  [[ ! -e "$parent" ]] || return 1
  until [[ -e "$parent" || "$parent" == "${parent:h}" ]]; do
    [[ ! -L "$parent" ]] || return 0
    parent="${parent:h}"
  done
  [[ -d "$parent" && ! -x "$parent" ]]
}

# Resolves the executable that the user's own PATH selects for a tool, so a
# tool step and sys-info act on the same program the user runs. REPLY is its
# absolute path. Status 0: usable. 1: not on PATH. 3: present but not used,
# with reply=(<reason>): on WSL a Windows program (a .exe file or one below
# /mnt/<drive>/), a world-writable executable, or on macOS an Apple Command
# Line Tools placeholder whose execution would open an installation dialog.
# 2: invalid name.
# Usage: _sys_tool_program <name>
_sys_tool_program() {
  emulate -L zsh
  local tool_name="${1:-}" program=""
  REPLY=""
  reply=()
  [[ -n "$tool_name" && "$tool_name" != */* && "$tool_name" != -* \
    && "$tool_name" != *[[:space:][:cntrl:]]* ]] || return 2
  command -v "$tool_name" &>/dev/null || return 1
  program=$(builtin whence -p -- "$tool_name" 2>/dev/null) || return 1
  [[ "$program" == /* && "$program" != *[[:cntrl:]]* ]] || return 1
  # Ownership checks resolve this path with :A, which drops link/.. as text.
  [[ "$program" != */../* ]] || program="${program:h:P}/${program:t}"
  REPLY="$program"
  if _sys_has_capability "environment:wsl" \
    && (( ${+functions[_sys_wsl_windows_program]} )) \
    && _sys_wsl_windows_program "$program"; then
    reply=("Windows executable")
    return 3
  fi
  if ! _sys_tool_program_safe "$program"; then
    reply=("world-writable executable")
    return 3
  fi
  if _sys_has_capability "os:darwin" \
    && (( ${+functions[_sys_macos_clt_placeholder]} )) \
    && _sys_macos_clt_placeholder "$tool_name" "$program"; then
    reply=("Command Line Tools placeholder")
    return 3
  fi
  return 0
}

# Freeze the lexical entry and canonical executable, including their ownership
# and identity. Root-owned sticky temporary ancestors are allowed, not writable
# installation directories. REPLY is an opaque record for equality checks.
_sys_update_program_state() {
  emulate -L zsh
  local program="${1:-}" target directory
  local -A literal_state=() target_state=() directory_state=() root_state=()
  [[ "$program" == /* && "$program" != *[[:cntrl:]]* \
    && -f "$program" && -x "$program" ]] || return 1
  zmodload -F zsh/stat b:zstat 2>/dev/null || return 1
  zstat -H root_state / 2>/dev/null \
    && zstat -L -H literal_state "$program" 2>/dev/null || return 1
  (( literal_state[uid] == EUID \
    || literal_state[uid] == root_state[uid] )) || return 1
  target="${program:A}"
  zstat -H target_state "$target" 2>/dev/null || return 1
  (( (target_state[mode] & 8#170000) == 8#100000 \
    && (target_state[uid] == EUID \
      || target_state[uid] == root_state[uid]) )) \
    && _sys_owner_only_write "${target_state[uid]}" "${target_state[gid]}" \
      "${target_state[mode]}" || return 1
  for directory in "${program:h}" "${target:h}"; do
    directory="${directory:A}"
    while true; do
      zstat -H directory_state "$directory" 2>/dev/null || return 1
      (( directory_state[uid] == EUID \
        || directory_state[uid] == root_state[uid] )) || return 1
      _sys_owner_only_write "${directory_state[uid]}" \
        "${directory_state[gid]}" "${directory_state[mode]}" \
        || (( directory_state[uid] == root_state[uid] \
          && (directory_state[mode] & 8#1000) != 0 )) || return 1
      [[ "$directory" == / ]] && break
      directory="${directory:h}"
    done
  done
  REPLY="$program|$target"
  local field
  for field in device inode uid gid mode nlink size mtime ctime; do
    REPLY+="|${literal_state[$field]}:${target_state[$field]}"
  done
}

# Bind an installed updater to its current bytes through an opened regular
# file. The digest provider is itself an absolute, owner-validated executable.
_sys_update_program_fingerprint() {
  emulate -L zsh
  # A descriptor number must not print as a float.
  unsetopt force_float
  local program="${1:-}" before after digest_program digest_state raw
  local MATCH MBEGIN MEND
  local -a match=() mbegin=() mend=() digest_args=()
  local -A opened_state=() path_state=()
  local -i10 input_fd=-1 digest_rc=0
  _sys_update_program_state "$program" || return 1
  before="$REPLY"
  if _sys_tool_program sha256sum; then
    digest_program="$REPLY"
  elif _sys_tool_program shasum; then
    digest_program="$REPLY"
    digest_args=(-a 256)
  else
    _sys_error "sha256sum or shasum is required to review installed update executables."
    return 1
  fi
  _sys_update_program_state "$digest_program" || return 1
  digest_state="$REPLY"
  zmodload zsh/system 2>/dev/null || return 1
  sysopen -r -o "$_SYS_OPEN_OPTIONS" -u input_fd \
    -- "${program:A}" 2>/dev/null || return 1
  {
    zstat -H opened_state -f "$input_fd" 2>/dev/null \
      && zstat -H path_state "${program:A}" 2>/dev/null || return 1
    (( (opened_state[mode] & 8#170000) == 8#100000 \
      && opened_state[device] == path_state[device] \
      && opened_state[inode] == path_state[inode] )) || return 1
    raw=$(_sys_run_bounded_probe 10 4096 \
      "$digest_program" "${digest_args[@]}" <&$(( input_fd )) 2>/dev/null) \
      || digest_rc=$?
  } always {
    exec {input_fd}<&-
  }
  (( digest_rc == 0 )) || return "$digest_rc"
  raw="${raw%%[[:space:]]*}"
  raw="${raw:l}"
  [[ "$raw" =~ '^[0-9a-f]{64}$' ]] || return 1
  _sys_update_program_state "$digest_program" || return 1
  [[ "$REPLY" == "$digest_state" ]] || return 1
  _sys_update_program_state "$program" || return 1
  after="$REPLY"
  [[ "$before" == "$after" ]] || return 1
  REPLY="$after|$raw"
}

# Re-resolve the selected command so PATH changes and symlink retargeting are
# rejected as well as changed bytes, inode, ownership, or writable mode.
_sys_update_program_revalidate() {
  emulate -L zsh
  local name="$1" program="$2" expected="$3" REPLY
  local -i validation_rc=0
  _sys_tool_program "$name" \
    && [[ "$REPLY" == "$program" ]] || return 1
  _sys_update_program_fingerprint "$program" || validation_rc=$?
  (( validation_rc == 0 )) || return "$validation_rc"
  [[ "$REPLY" == "$expected" ]]
}

# True when the tool's active executable is usable (see _sys_tool_program).
_sys_tool_available() {
  local REPLY
  local -a reply=()
  _sys_tool_program "${1:-}"
}

# Owned diagnostic probes execute the same vetted native program that PATH
# selected. Generic bounded/timeout helpers retain arbitrary callback lookup.
# Usage: _sys_run_native_probe [--merge-stderr] seconds max-bytes tool [args...]
_sys_run_native_probe() {
  emulate -L zsh
  local -a probe_options=() reply=()
  if [[ "${1:-}" == --merge-stderr ]]; then
    probe_options=(--merge-stderr)
    shift
  fi
  (( $# >= 3 )) || return 2
  local seconds="$1" max_bytes="$2" tool_name="$3" REPLY="" program=""
  shift 3
  _sys_tool_program "$tool_name" || return $?
  program="$REPLY"
  [[ "$program" == /* && -f "$program" && -x "$program" ]] || return 1
  _sys_run_bounded_probe "${probe_options[@]}" "$seconds" "$max_bytes" \
    "$program" "$@" </dev/null
}

# REPLY: a safe absolute uname, ps, ss or lsof for capability bootstrap. Do not
# consult the registry here: these programs help build it. None is an Apple
# CLT stub.
_sys_bootstrap_program() {
  emulate -L zsh
  local tool_name="${1:-}" program=""
  REPLY=""
  case "$tool_name" in uname|ps|ss|lsof) ;; *) return 2 ;; esac
  program=$(builtin whence -p -- "$tool_name" 2>/dev/null) || return 1
  [[ "$program" == /* && -f "$program" && -x "$program" ]] || return 1
  _sys_tool_program_safe "$program" || return 3
  # Check the lexical Windows candidate first; ordinary native paths need no
  # detector query. WSL remains a Linux environment, never a Darwin env flag.
  if [[ "$OSTYPE" == linux* ]] \
    && (( ${+functions[_sys_wsl_windows_program]} )) \
    && _sys_wsl_windows_program "$program" \
    && (( ${+functions[_sys_wsl_detect]} )) && _sys_wsl_detect; then
    return 3
  fi
  REPLY="$program"
}

# reply: the global npm packages of one nvm runtime, read from its
# lib/node_modules directory without running Node, each a plain name or
# @scope/name. The npm and corepack packages that ship with every runtime are
# left out. A runtime without that directory has none. Status 1, with an empty
# reply, when the directory is a symbolic link or another non-directory, or
# when it or a scope below it cannot be listed.
# Usage: _sys_nvm_global_packages <runtime-dir>
_sys_nvm_global_packages() {
  emulate -L zsh
  local runtime="${1:-}" modules="${1:-}/lib/node_modules" entry scoped
  reply=()
  # A parent that cannot be searched hides the directory; it is not absent.
  for entry in "$runtime" "$runtime/lib"; do
    [[ -e "$entry" || -L "$entry" ]] || return 0
    [[ -d "$entry" && -x "$entry" ]] || return 1
  done
  [[ -e "$modules" || -L "$modules" ]] || return 0
  [[ -d "$modules" && ! -L "$modules" && -r "$modules" && -x "$modules" ]] \
    || return 1
  for entry in "$modules"/*(N); do
    case "${entry:t}" in
      npm|corepack) ;;
      @*)
        [[ -d "$entry" && -r "$entry" && -x "$entry" ]] || {
          reply=()
          return 1
        }
        for scoped in "$entry"/*(N); do
          reply+=("${entry:t}/${scoped:t}")
        done
        ;;
      *) reply+=("${entry:t}") ;;
    esac
  done
}

# --- Update step primitives ---------------------------------------------------
# Shared by the sys-update*.zsh modules: argument grammars, the trusted program
# validator, and the Darwin Homebrew askpass guard.

# 0 authorizes; 3 is a successful cancellation for the public caller; 1 is
# unavailable confirmation. Preserve terminal interruption statuses.
_sys_update_owner_authorize() {
  emulate -L zsh
  local assume_yes="$1" subject="$2"
  (( assume_yes )) && return 0
  local -i confirm_rc=0
  _sys_confirm_ask "Authorize $subject with this installed owner and scope?" \
    || confirm_rc=$?
  case "$confirm_rc" in
    0) return 0 ;;
    1) _sys_report_result skipped "cancelled"; return 3 ;;
    130|143) return "$confirm_rc" ;;
    *)
      _sys_error "Confirmation is unavailable; review --dry-run and pass --yes explicitly."
      return 1
      ;;
  esac
}

# Report a failed review observation while preserving actual interruptions.
_sys_update_owner_failure() {
  emulate -L zsh
  local -i failure_rc="$1"
  _sys_error "$2"
  (( failure_rc == 130 || failure_rc == 143 )) && return "$failure_rc"
  return 1
}

# Read one native Homebrew root; keep probes passive and validate the returned
# directory through the suite's existing trusted-directory contract.
_sys_update_homebrew_prefix() {
  emulate -L zsh
  local manager="$1" prefix
  local -i probe_rc=0
  local -x HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_CURL_RETRIES=0
  local -x HOMEBREW_NO_ANALYTICS=1 HOMEBREW_NO_ENV_HINTS=1
  prefix=$(_sys_run_bounded_probe 10 4096 "$manager" --prefix \
    </dev/null 2>/dev/null) || probe_rc=$?
  (( probe_rc == 0 )) || return "$probe_rc"
  [[ "$prefix" == /* && "$prefix" != *[[:cntrl:]]* ]] || return 1
  _sys_resolve_trusted_dir "$prefix"
}

# Display native removal observations as advisory child output. They never
# refresh metadata or remove anything; an unavailable observation blocks review.
_sys_update_brew_removal_preview() {
  emulate -L zsh
  local manager="$1" operation output line
  local -i probe_rc=0
  local -x HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_CURL_RETRIES=0
  local -x HOMEBREW_NO_ANALYTICS=1 HOMEBREW_NO_ENV_HINTS=1
  for operation in autoremove cleanup; do
    _sys_section "Homebrew $operation candidates (advisory)"
    _sys_dim "\$ ${(q)manager} $operation --dry-run"
    output=$(_sys_run_bounded_probe --merge-stderr 60 262144 \
      "$manager" "$operation" --dry-run </dev/null) || probe_rc=$?
    if (( probe_rc != 0 )); then
      _sys_error "Homebrew $operation preview failed; refusing the update."
      (( probe_rc == 130 || probe_rc == 143 )) && return "$probe_rc"
      return 1
    fi
    if [[ -n "$output" ]]; then
      for line in "${(@f)output}"; do _sys_dim "$line"; done
    else
      _sys_dim "No current candidates reported."
    fi
  done
}

# Distinguish an unsupported option from an operand, including an empty one.
_sys_unexpected_argument() {
  case "$2" in
    -h|--help) _sys_error "--help must be the only argument." ;;
    -*) _sys_error "Unknown option: $2" ;;
    *) _sys_error "$1 accepts no positional arguments." ;;
  esac
  return 2
}

# Return 0 and set REPLY to "run" or "help"; invalid arguments return 2.
_sys_update_parse_no_args() {
  local command_name="$1"
  shift
  REPLY="run"
  if (( $# == 0 )); then
    return 0
  fi
  if (( $# == 1 )) && [[ "$1" == "-h" || "$1" == "--help" ]]; then
    print -u2 -r -- "Usage: $command_name [-h|--help]"
    REPLY="help"
    return 0
  fi
  _sys_unexpected_argument "$command_name" "$1"
}

# Shared grammar for the plan-based updaters: [--dry-run] [-y|--yes] [-h|--help].
# Returns 0 with reply=(dry_run assume_yes), or REPLY="help" after printing
# usage. Unknown or extra arguments return 2 before any probe runs.
_sys_update_parse_plan_flags() {
  local command_name="$1"
  shift
  local -i assume_yes=0 dry_run=0
  REPLY="run"
  reply=()
  while (( $# )); do
    case "$1" in
      -h|--help)
        (( $# == 1 && ! dry_run && ! assume_yes )) || {
          _sys_error "--help must be the only argument."
          return 2
        }
        print -u2 -r -- \
          "Usage: $command_name [--dry-run] [-y|--yes] [-h|--help]"
        REPLY="help"
        return 0
        ;;
      --dry-run) dry_run=1 ;;
      -y|--yes)  assume_yes=1 ;;
      -*)
        _sys_error "Unknown option: $1"
        return 2
        ;;
      *)
        _sys_error "$command_name accepts no positional arguments."
        return 2
        ;;
    esac
    shift
  done
  reply=("$dry_run" "$assume_yes")
  return 0
}

# True when <path> is a fixed failing program that root vouches for: a
# root-owned, singly linked, executable regular file that group and other
# users cannot write.
_sys_brew_askpass_trusted_false() {
  local program="${1:-}"
  local -A program_state=()
  zmodload -F zsh/stat b:zstat 2>/dev/null \
    && [[ "$program" == /* && -f "$program" && ! -L "$program" \
      && -x "$program" ]] \
    && zstat -H program_state "$program" 2>/dev/null || return 1
  (( program_state[uid] == 0 \
    && program_state[nlink] == 1 \
    && (program_state[mode] & 8#22) == 0 ))
}

# REPLY: the askpass program for Homebrew's internal `sudo -A` on macOS. It
# always fails, so a cask that needs an unavailable credential fails instead
# of prompting invisibly. /usr/bin/false is used when it passes the validator.
# Otherwise a private script whose only command is `exit 1` is created below
# the validated temporary root; the caller removes it with
# _sys_brew_askpass_release after the Homebrew run. Status 1: neither exists.
_sys_brew_askpass_program() {
  REPLY=""
  if _sys_brew_askpass_trusted_false /usr/bin/false; then
    REPLY="/usr/bin/false"
    return 0
  fi
  _sys_brew_askpass_private
}

# REPLY: a new private askpass script, <temp-root>/zdx-sys-askpass.XXXXXX/
# false-askpass, mode 0700, containing only "#!/bin/sh" and "exit 1". Its
# interpreter must be root-owned and not writable by group or other users.
_sys_brew_askpass_private() {
  emulate -L zsh
  REPLY=""
  { zmodload -F zsh/stat b:zstat && zmodload zsh/system; } 2>/dev/null || return 1
  local -A file_state=()
  [[ -f /bin/sh && -x /bin/sh ]] \
    && zstat -H file_state /bin/sh 2>/dev/null || return 1
  (( file_state[uid] == 0 && (file_state[mode] & 8#22) == 0 )) || return 1
  _sys_temp_parent_safe "${TMPDIR:-/tmp}" || return 1
  local temp_parent="$REPLY" askpass_dir="" askpass_program=""
  REPLY=""
  askpass_dir=$(umask 077; command mktemp -d \
    "${temp_parent%/}/zdx-sys-askpass.XXXXXX" 2>/dev/null) || return 1
  local -i write_fd=-1 created=0
  {
    [[ "${askpass_dir:h}" == "$temp_parent" \
      && "${askpass_dir:t}" == zdx-sys-askpass.* \
      && -d "$askpass_dir" && ! -L "$askpass_dir" && -O "$askpass_dir" ]] \
      || return 1
    askpass_program="$askpass_dir/false-askpass"
    sysopen -w -m 0700 -o create,excl,nofollow,cloexec -u write_fd \
      -- "$askpass_program" 2>/dev/null || return 1
    print -r -u $write_fd -- $'#!/bin/sh\nexit 1' || return 1
    exec {write_fd}>&-
    write_fd=-1
    file_state=()
    zstat -LH file_state -- "$askpass_program" 2>/dev/null || return 1
    (( file_state[uid] == EUID && file_state[nlink] == 1 \
      && (file_state[mode] & 8#170000) == 8#100000 \
      && (file_state[mode] & 8#777) == 8#700 \
      && file_state[size] == 17 )) || return 1
    created=1
  } always {
    (( write_fd >= 0 )) && exec {write_fd}>&-
    if (( ! created )); then
      [[ -n "$askpass_program" && -f "$askpass_program" \
        && ! -L "$askpass_program" ]] \
        && command rm -f -- "$askpass_program" 2>/dev/null
      [[ -d "$askpass_dir" && ! -L "$askpass_dir" ]] \
        && command rmdir -- "$askpass_dir" 2>/dev/null
    fi
  }
  (( created )) || return 1
  REPLY="$askpass_program"
}

# Removes the private askpass fallback after a Homebrew run; a no-op for
# /usr/bin/false. Only the exact private layout below a directory owned by
# this user is removed.
_sys_brew_askpass_release() {
  emulate -L zsh
  local askpass_program="${1:-}"
  [[ -n "$askpass_program" && "$askpass_program" != /usr/bin/false ]] \
    || return 0
  local askpass_dir="${askpass_program:h}"
  [[ "${askpass_program:t}" == false-askpass \
    && "${askpass_dir:t}" == zdx-sys-askpass.* \
    && "$askpass_dir" == /* && "$askpass_dir" == "${askpass_dir:A}" \
    && -d "$askpass_dir" && ! -L "$askpass_dir" && -O "$askpass_dir" ]] \
    || return 1
  if [[ -e "$askpass_program" || -L "$askpass_program" ]]; then
    [[ -f "$askpass_program" && ! -L "$askpass_program" \
      && -O "$askpass_program" ]] || return 1
    command rm -f -- "$askpass_program" || return 1
  fi
  command rmdir -- "$askpass_dir"
}

# REPLY: the canonical path of a program that only root can change, directories
# included. A snap that links to the snapd binary keeps the path of its link,
# because that binary is the client or the daemon depending on the name it gets.
_sys_update_resolve_trusted_program() {
  local requested_program="${1:-dnf}"
  [[ "$requested_program" == "apk" \
    || "$requested_program" == "apt-config" \
    || "$requested_program" == "curl" \
    || "$requested_program" == "dnf" \
    || "$requested_program" == "dpkg" \
    || "$requested_program" == "dpkg-query" \
    || "$requested_program" == "env" \
    || "$requested_program" == "gpg" \
    || "$requested_program" == "install" \
    || "$requested_program" == "pacman" \
    || "$requested_program" == "snap" \
    || "$requested_program" == "softwareupdate" \
    || "$requested_program" == "zsh" \
    || "$requested_program" == "zypper" ]] || return 2
  local program
  program=$(whence -p "$requested_program" 2>/dev/null) || return 1
  [[ "$program" == /* && "$program" != *[[:cntrl:]]* ]] || return 1
  # :A drops link/.. as text, which can lead to another directory.
  [[ "$program" != */../* ]] || program="${program:h:P}/${program:t}"
  local invocation="${program:h:A}/${program:t}"
  program="${program:A}"
  local -A program_state=()
  zmodload -F zsh/stat b:zstat 2>/dev/null \
    && [[ -f "$program" && ! -L "$program" && -x "$program" ]] \
    && zstat -H program_state "$program" 2>/dev/null || return 1
  (( program_state[uid] == 0 \
    && (program_state[mode] & 8#22) == 0 )) || return 1
  if [[ "$requested_program" == snap && "${program:t}" != snap ]]; then
    # One link straight to the file leaves no other directory to check.
    local -a link=()
    zstat -A link +link -- "$invocation" 2>/dev/null || return 1
    [[ "${link[1]}" == /* ]] || link[1]="${invocation:h}/${link[1]}"
    [[ "${link[1]:a}" == "$program" ]] || return 1
  else
    invocation="$program"
  fi
  local -A directory_state=()
  local directory_cursor="" directory_component
  for directory_component in "${(@s:/:)${program:h}}" \
    "${(@s:/:)${invocation:h}}"; do
    # Each path starts with an empty component.
    [[ -n "$directory_component" ]] || { directory_cursor=""; continue; }
    directory_cursor+="/$directory_component"
    [[ -d "$directory_cursor" && ! -L "$directory_cursor" ]] \
      && zstat -H directory_state "$directory_cursor" 2>/dev/null \
      || return 1
    (( directory_state[uid] == 0 \
      && (directory_state[mode] & 8#22) == 0 )) || return 1
  done
  REPLY="$invocation"
}

# --- Privileged update session ------------------------------------------------
# One announced sudo authentication plus an owned, non-interactive timestamp
# refresher, shared by update-apt and the update-system aggregate.

# Small predicate so tests can model an interactive terminal without a PTY.
_sys_update_can_prompt() {
  [[ -t 0 && -t 2 ]]
}

# Report whether an aggregate step can require the shared sudo authorization.
# Homebrew formulae normally remain unprivileged, but macOS casks can delegate
# installer packages to sudo, so the Darwin aggregate keeps the same bounded
# credential alive through that adjacent step as well.
_sys_update_step_requires_privilege() {
  local command_name="${1:-}"
  case "$command_name" in
    update-apt|_sys_update_platform_packages|update-snap)
      return 0
      ;;
    update-brew)
      _sys_has_capability "os:darwin"
      ;;
    *)
      return 1
      ;;
  esac
}

# Authenticate sudo once, announced, when the authorized plan contains a
# privileged package step. The caller scopes a non-interactive timestamp
# refresher to the consecutive package entries. Suite-owned privilege calls use
# sudo -n; Darwin Homebrew receives a fixed failing askpass guard. An unavailable
# credential therefore becomes a visible failure, not a second prompt.
# REPLY is 1 only when a credential is cached. A missing or rejected credential
# is advisory and returns 0. An interrupted sudo returns its own status (130 or
# 143) with REPLY=0, and the caller must then start no step.
_sys_update_preauthenticate() {
  REPLY=0
  local entry command_name
  local -i privileged=0 darwin_homebrew=0 authentication_rc=0
  for entry in "$@"; do
    command_name="${entry#*;}"
    _sys_update_step_requires_privilege "$command_name" && privileged=1
    [[ "$command_name" == "update-brew" ]] && darwin_homebrew=1
  done
  (( privileged )) || return 0
  (( EUID != 0 )) || return 0
  _sys_has_capability "privilege:sudo" \
    && command -v 'sudo' &>/dev/null || return 0
  command 'sudo' -n true 2>/dev/null || authentication_rc=$?
  if (( authentication_rc == 0 )); then
    REPLY=1
    return 0
  fi
  (( authentication_rc == 130 || authentication_rc == 143 )) \
    && return $authentication_rc
  _sys_update_can_prompt || return 0

  _sys_info \
    "Privileged operation: sudo -v (authenticate once for the authorized package steps)"
  _sys_dim "Later ZDX privilege calls use sudo -n."
  if (( darwin_homebrew )) && _sys_has_capability "os:darwin"; then
    _sys_dim \
      "macOS Homebrew cask operations use a fixed non-interactive askpass guard."
  fi
  authentication_rc=0
  command 'sudo' -v >&2 || authentication_rc=$?
  if (( authentication_rc == 0 )); then
    REPLY=1
  elif (( authentication_rc == 130 || authentication_rc == 143 )); then
    return $authentication_rc
  else
    _sys_warn \
      "sudo authentication failed; privileged steps will fail without reprompting."
  fi
  return 0
}

# Announce an authorized narrow scope, authenticate once, and return only the
# final nonprompting prefix. The caller revalidates its resource after this.
# An aggregate scopes _SYS_PRIVILEGE_NONINTERACTIVE=1 after its authentication.
_sys_privilege_authorize() {
  emulate -L zsh
  (( $# > 0 )) || return 2
  local operation
  local -a prefix=()
  _sys_resolve_privilege_prefix || return $?
  prefix=("${reply[@]}")
  (( ${#prefix} )) && prefix=("sudo" -n)
  local label="${(j: :)prefix}"
  for operation in "$@"; do
    _sys_info "Privileged operation: ${label:+$label }$operation"
  done
  if (( ${#prefix} )) && [[ "${_SYS_PRIVILEGE_NONINTERACTIVE:-0}" == 0 ]]; then
    _sys_info "Privileged authentication: sudo -v"
    local -i authentication_rc=0
    command 'sudo' -v </dev/null >&2 || authentication_rc=$?
    if (( authentication_rc != 0 )); then
      (( authentication_rc == 130 || authentication_rc == 143 )) && return $authentication_rc
      _sys_error "sudo authentication failed; no privileged mutation was started."
      return "$authentication_rc"
    fi
  fi
  _sys_capabilities_refresh || return 1
  reply=("${prefix[@]}")
}

# --- Sudo timestamp refresher -----------------------------------------------
# sudo keeps its timestamp per terminal session by default (sudoers
# timestamp_type=tty): a refresh counts only when it runs on the controlling
# terminal and in the session of the authentication. The refresher therefore
# runs as a process substitution of this shell. It shares the caller's session
# and terminal, never enters the interactive job table, and in an interactive
# shell runs in its own process group, so neither terminal signals nor job
# notifications reach it. Its only output is a private status pipe that the
# caller reads:
#
#   zdx-sudo-keepalive-ready <pid> <ok|failed>     after the first refresh
#   zdx-sudo-keepalive-stopped <pid> <ok|failed>   after the stop request
#
# The handle zdx-sudo-keepalive-<pid>-<fd>-<device>-<inode> names the worker,
# the caller's descriptor for that pipe, and the pipe's identity.

# Waits for the next refresh while noticing a stop request within a quarter of
# a second: a trapped signal does not interrupt zselect, so the 30-second
# interval is sliced. Status 0: stop requested; 1: the interval elapsed; 2:
# zsh/zselect is unavailable.
_sys_update_sudo_keepalive_wait() {
  zmodload zsh/zselect 2>/dev/null || return 2
  local -i slice=0
  while (( slice++ < 120 )); do
    (( ${_sys_keepalive_stop_requested:-0} )) && return 0
    zselect -t 25 2>/dev/null
  done
  (( ${_sys_keepalive_stop_requested:-0} )) && return 0
  return 1
}

# True while the invoking shell still owns this worker. A worker re-parented
# after its caller exited never refreshes on that caller's behalf.
_sys_update_sudo_keepalive_caller_alive() {
  local caller_pid="${1:-}"
  [[ "$caller_pid" == <-> ]] || return 1
  if [[ -n "${sysparams[ppid]:-}" ]]; then
    [[ "${sysparams[ppid]}" == "$caller_pid" ]] || return 1
  fi
  builtin kill -0 "$caller_pid" 2>/dev/null
}

# Usage: _sys_update_sudo_keepalive_worker <caller-pid>
_sys_update_sudo_keepalive_worker() {
  emulate -L zsh
  setopt NO_MONITOR NO_NOTIFY
  zmodload zsh/system 2>/dev/null || return 1
  local caller_pid="${1:-}" worker_pid="${sysparams[pid]:-}"
  local refresh_state=ok
  [[ "$caller_pid" == <-> && "$worker_pid" == <-> ]] || return 1
  local -i _sys_keepalive_stop_requested=0 wait_rc=0
  trap '_sys_keepalive_stop_requested=1' TERM
  command 'sudo' -n -v </dev/null >/dev/null 2>&1 || refresh_state=failed
  print -r -- "zdx-sudo-keepalive-ready $worker_pid $refresh_state" \
    || return 1
  while true; do
    _sys_update_sudo_keepalive_wait
    wait_rc=$?
    (( wait_rc == 0 )) && break
    (( wait_rc == 1 )) || return 1
    _sys_update_sudo_keepalive_caller_alive "$caller_pid" || return 0
    # A failed refresh is never retried; the worker only awaits its stop.
    [[ "$refresh_state" == ok ]] || continue
    command 'sudo' -n -v </dev/null >/dev/null 2>&1 || refresh_state=failed
  done
  print -r -- "zdx-sudo-keepalive-stopped $worker_pid $refresh_state"
}

# Stops one worker and closes its status pipe. It drains the status records,
# sends TERM only while the open pipe proves that the worker still runs, so
# the PID cannot belong to another process, and then waits up to five
# seconds for the acknowledgement and the end of the pipe, which confirms the
# exit. It fails unless both arrive: a worker that ended on its own stopped
# renewing the timestamp. REPLY: the acknowledged refresh state (ok, failed,
# or empty).
# Usage: _sys_update_sudo_keepalive_terminate <worker-pid> <status-fd>
_sys_update_sudo_keepalive_terminate() {
  emulate -L zsh
  local worker_pid="${1:-}" status_fd="${2:-}"
  REPLY=""
  [[ "$worker_pid" == <-> && "$status_fd" == <-> ]] || return 2
  zmodload zsh/zselect 2>/dev/null || return 1
  local record="" refresh_state=""
  # zselect names the ready descriptors in reply, which belongs to the caller.
  local -a record_fields=() reply=()
  local -i attempt=0 exited=0 signaled=0 read_rc=0
  while (( ++attempt <= 500 )); do
    if zselect -t 1 -r "$status_fd" 2>/dev/null; then
      record=""
      IFS= read -r -u "$status_fd" record
      read_rc=$?
      if (( read_rc != 0 )) && [[ -z "$record" ]]; then
        exited=1
        break
      fi
      IFS=' ' read -rA record_fields <<< "$record"
      if (( ${#record_fields} == 3 )) \
        && [[ "${record_fields[1]}" == zdx-sudo-keepalive-stopped \
          && "${record_fields[2]}" == "$worker_pid" \
          && ( "${record_fields[3]}" == ok \
            || "${record_fields[3]}" == failed ) ]]; then
        refresh_state="${record_fields[3]}"
      fi
      continue
    fi
    if (( ! signaled )); then
      builtin kill -TERM "$worker_pid" 2>/dev/null || true
      signaled=1
    fi
  done
  exec {status_fd}<&-
  REPLY="$refresh_state"
  (( exited )) && [[ -n "$refresh_state" ]]
}

# Starts the refresher for the consecutive privileged entries after the caller
# holds a fresh sudo timestamp. REPLY: the private handle. The worker renews
# the timestamp once before it reports ready, so a refresher that cannot renew
# this session's timestamp is reported now instead of failing silently later.
# Status 0: running; 1: not running, after a warning; 2: invalid argument.
_sys_update_start_sudo_keepalive() {
  emulate -L zsh
  local authenticated="${1:-0}"
  REPLY=""
  [[ "$authenticated" == 0 || "$authenticated" == 1 ]] || return 2
  (( authenticated && EUID != 0 )) || return 0
  _sys_has_capability "privilege:sudo" \
    && command -v 'sudo' &>/dev/null || return 0
  local start_warning="Sudo timestamp refresh could not start; privileged steps will still fail rather than reprompt."
  { zmodload zsh/system zsh/zselect && zmodload -F zsh/stat b:zstat; } 2>/dev/null || {
    _sys_warn "$start_warning"
    return 1
  }
  local caller_pid="${sysparams[pid]:-}"
  [[ "$caller_pid" == <-> ]] || {
    _sys_warn "$start_warning"
    return 1
  }

  # exec keeps only the new descriptor; a redirection of another stream on
  # this line would replace the caller's own stream permanently.
  local -i status_fd=-1
  exec {status_fd}< <(
    _sys_update_sudo_keepalive_worker "$caller_pid" </dev/null 2>/dev/null
  )
  (( status_fd >= 0 )) || {
    _sys_warn "$start_warning"
    return 1
  }
  # zsh reports the PID it started; the worker reports its own.
  local started_pid="${sysparams[procsubstpid]:-}"
  local record=""
  local -a record_fields=() reply=()
  if ! zselect -t 1000 -r "$status_fd" 2>/dev/null; then
    # No ready record within ten seconds. Closing the pipe ends the worker at
    # its first write, which follows its first refresh.
    exec {status_fd}<&-
    _sys_warn "$start_warning"
    return 1
  fi
  IFS= read -r -u "$status_fd" record || record=""
  IFS=' ' read -rA record_fields <<< "$record"

  local worker_pid="${record_fields[2]:-}"
  if (( ${#record_fields} != 3 )) \
    || [[ "${record_fields[1]}" != zdx-sudo-keepalive-ready \
      || "$worker_pid" != <-> \
      || ( "${record_fields[3]}" != ok && "${record_fields[3]}" != failed ) ]] \
    || [[ -n "$started_pid" && "$started_pid" != "$worker_pid" ]]; then
    # Only the PID that zsh itself started may be signaled.
    if [[ "$started_pid" == <-> ]]; then
      _sys_update_sudo_keepalive_terminate "$started_pid" "$status_fd" \
        || true
    else
      exec {status_fd}<&-
    fi
    REPLY=""
    _sys_warn "$start_warning"
    return 1
  fi

  if [[ "${record_fields[3]}" != ok ]]; then
    _sys_update_sudo_keepalive_terminate "$worker_pid" "$status_fd" || true
    REPLY=""
    _sys_warn \
      "Sudo timestamp refresh does not work in this terminal session (sudo -n -v failed); a privileged step that outlasts sudo's timestamp timeout will fail rather than reprompt."
    return 1
  fi

  local -A pipe_state=()
  if ! zstat -H pipe_state -f "$status_fd" 2>/dev/null \
    || [[ "${pipe_state[device]:-}" != <-> \
      || "${pipe_state[inode]:-}" != <-> ]]; then
    _sys_update_sudo_keepalive_terminate "$worker_pid" "$status_fd" || true
    REPLY=""
    _sys_warn "$start_warning"
    return 1
  fi
  _sys_verbose_dim \
    "Sudo timestamp refresh is active only for the authorized package entries." \
    || true
  REPLY="zdx-sudo-keepalive-${worker_pid}-${status_fd}-${pipe_state[device]}-${pipe_state[inode]}"
  return 0
}

# Stops the refresher named by a handle from _sys_update_start_sudo_keepalive.
# It acts only while the handle's descriptor is still the same private pipe,
# and warns when a refresh failed during the run. Status 0 when the worker's
# exit is confirmed.
_sys_update_stop_sudo_keepalive() {
  emulate -L zsh
  local MATCH MBEGIN MEND
  local keepalive_handle="${1:-}"
  local -a match=() mbegin=() mend=()
  [[ "$keepalive_handle" \
    =~ '^zdx-sudo-keepalive-([0-9]+)-([0-9]+)-([0-9]+)-([0-9]+)$' ]] \
    || return 2
  local worker_pid="${match[1]}" status_fd="${match[2]}"
  local pipe_device="${match[3]}" pipe_inode="${match[4]}"
  (( ${#status_fd} <= 6 && status_fd > 2 )) || return 2
  { zmodload zsh/zselect && zmodload -F zsh/stat b:zstat; } 2>/dev/null || return 1
  local -A pipe_state=()
  zstat -H pipe_state -f "$status_fd" 2>/dev/null \
    && [[ "${pipe_state[device]}" == "$pipe_device" \
      && "${pipe_state[inode]}" == "$pipe_inode" ]] || return 1

  local REPLY=""
  local -i terminate_rc=0
  _sys_update_sudo_keepalive_terminate "$worker_pid" "$status_fd" \
    || terminate_rc=$?
  if [[ "$REPLY" == failed ]]; then
    _sys_warn \
      "Sudo timestamp refresh failed during this run; a later privileged step may have failed rather than reprompt."
  fi
  return $terminate_rc
}

# --- Menu helpers (canonical: args = output positions) ----------------------

_sys_menu_validate_fields() {
  local field
  for field in "$@"; do
    if [[ "$field" == *'|'* || "$field" == *$'\n'* \
      || "$field" == *$'\r'* || "$field" == *$'\0'* ]]; then
      _sys_error \
        "Invalid menu field: pipe, LF, CR, and NUL characters are not allowed."
      return 2
    fi
  done
}

_sys_menu_missing_requirements() {
  local command_name="$1"
  local -a missing=()
  local deps dep

  # A dependency counts only when the command can use it: not a Windows
  # program on WSL, a world-writable file, or a macOS Command Line Tools
  # placeholder (see _sys_tool_program).
  deps=$(_sys_cmd_deps "$command_name")
  if [[ -n "$deps" ]]; then
    for dep in ${(s:,:)deps}; do
      _sys_tool_available "$dep" || missing+=("$dep")
    done
  fi

  case "$command_name" in
    update-node)
      if ! builtin whence -p fnm &>/dev/null; then
        if [[ -d "${NVM_DIR:-$HOME/.nvm}" ]]; then
          (( ${+functions[nvm]} )) || missing+=("loaded nvm")
        else
          missing+=("fnm or nvm")
        fi
      fi
      ;;
    update-omz)
      if [[ -z "${ZSH:-}" \
        || ( ! -e "$ZSH/.git" && ! -L "$ZSH/.git" ) ]]; then
        missing+=("Oh My Zsh Git checkout")
      fi
      ;;
    update-snap|clean-snaps)
      _sys_has_capability "runtime:snapd" || missing+=("snapd")
      ;;
    clean-journal)
      _sys_has_capability "service:systemd" || missing+=("systemd")
      ;;
    sys-services)
      _sys_has_capability "service:unavailable" \
        && missing+=("systemd or launchd")
      ;;
    sys-processes)
      _sys_has_capability "process:unavailable" \
        && missing+=("procps or BSD ps")
      ;;
    sys-ports)
      _sys_has_capability "ports:unavailable" && missing+=("lsof or ss")
      ;;
  esac

  (( ${#missing[@]} > 0 )) && print -r -- "${(j:, :)missing}"
  return 0
}

# REPLY: advisory host context that a command needs and the host lacks, such
# as WSL for sys-wsl, or empty. The command repeats the check and reports that
# it does not apply.
_sys_menu_unavailable_context() {
  REPLY=""
  case "${1:-}" in
    sys-wsl)
      _sys_has_capability "environment:wsl" || REPLY="WSL"
      ;;
  esac
  return 0
}

_sys_menu_section() {
  (( $# >= 1 && $# <= 2 )) || {
    _sys_error "A menu section requires a title and optional description."
    return 2
  }

  local title="${1:-}"
  local description="${2:-}"
  [[ -n "$title" ]] || {
    _sys_error "A menu section title cannot be empty."
    return 2
  }
  _sys_menu_validate_fields "$title" "$description" || return $?

  printf "── %s ──|:|%s\n" "$title" "$description"
}

_sys_menu_entry() {
  (( $# == 3 )) || {
    _sys_error "A menu entry requires label, command, and description fields."
    return 2
  }

  local label="${1:-}"
  local command_name="${2:-}"
  local description="${3:-}"
  if [[ -z "$label" || -z "$command_name" || -z "$description" ]]; then
    _sys_error "Menu entry fields cannot be empty."
    return 2
  fi
  _sys_menu_validate_fields "$label" "$command_name" "$description" || return $?

  local missing REPLY
  missing=$(_sys_menu_missing_requirements "$command_name") || return $?
  _sys_menu_unavailable_context "$command_name" || return $?
  local -a facts=()
  [[ -n "$missing" ]] && facts+=("missing: $missing")
  [[ -n "$REPLY" ]] && facts+=("unavailable: $REPLY")

  # docs/menu-spec.md: an unavailable action keeps its command field and is
  # marked by a leading circle plus the requirement or context in text.
  if (( ${#facts} > 0 )); then
    printf "  ○ %s (%s)|%s|%s\n" \
      "$label" "${(j:; :)facts}" "$command_name" "$description"
  else
    printf "  %s|%s|%s\n" "$label" "$command_name" "$description"
  fi
}

# --- fzf preset for the sys suite -------------------------------------------

# >>> zdx-primitive owner-only-write
# Private: true when only its owner and root can write an object with this
# owner, group and mode. Group write access passes only on an object of the
# current user, and only for a group that lets no other account in:
# - Linux: the current user is its only member. Debian, Ubuntu and Fedora give
#   every user such a group and the umask 002, so new files are group-writable.
#   /etc/passwd and /etc/group must name both, which excludes network accounts.
# - macOS: admin (80), the group of Homebrew's directories. Its members can
#   already become root.
# Access control lists are not read. Usage: _sys_owner_only_write UID GID MODE
_sys_owner_only_write() {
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

# REPLY is the canonical directory for an absolute, already-normalized path.
# Every link met while resolving it, including the links that a target
# reaches (at most 40), is accepted only as a root-owned system alias, such as
# macOS /var and /tmp, or above the final directory when the current user owns
# it inside a directory owned by root or the current user that no other user
# can write. This mirrors the core _zdx_resolve_trusted_dir so the
# suite stays sourceable on its own.
_sys_resolve_trusted_dir() {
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
        && _sys_owner_only_write "${parent_state[uid]}" \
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
_sys_temp_parent_safe() {
  emulate -L zsh
  zmodload -F zsh/stat b:zstat 2>/dev/null || return 1
  local temp_parent="${1:-}"
  REPLY=""

  _sys_resolve_trusted_dir "$temp_parent" || return 1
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
    && _sys_owner_only_write "${parent_state[uid]}" "${parent_state[gid]}" \
      "${parent_state[mode]}"; then
    :
  elif (( parent_state[uid] == root_state[uid] \
    && (parent_state[mode] & 8#1000) != 0 \
    && (parent_state[mode] & 8#2) != 0 )); then
    :
  else
    return 1
  fi
  local ancestor="${temp_parent:h}"
  while true; do
    parent_state=()
    [[ -d "$ancestor" && ! -L "$ancestor" ]] \
      && zstat -LH parent_state -- "$ancestor" 2>/dev/null || return 1
    (( parent_state[uid] == root_state[uid] || parent_state[uid] == EUID )) \
      || return 1
    _sys_owner_only_write "${parent_state[uid]}" "${parent_state[gid]}" \
      "${parent_state[mode]}" \
      || (( parent_state[uid] == root_state[uid] \
        && (parent_state[mode] & 8#1000) != 0 \
        && (parent_state[mode] & 8#2) != 0 )) || return 1
    [[ "$ancestor" == / ]] && break
    ancestor="${ancestor:h}"
  done
  REPLY="$temp_parent"
}

_sys_fzf() {
  local -a options=(
    --height=80%
    --layout=reverse
    --border=rounded
    --delimiter='[|]'
    --with-nth=1
    --pointer='▶'
    --preview='case {2} in :) printf "%s\n" {3} ;; *) printf "Command: %s\n\n%s\n" {2} {3} ;; esac'
    --preview-window='down:4:wrap'
  )

  options+=('--color=16,fg:-1,bg:-1,fg+:-1,bg+:-1,border:-1:dim,info:yellow')

  if typeset -f _zdx_fzf_color_opts &>/dev/null; then
    local theme_option
    theme_option=$(_zdx_fzf_color_opts)
    [[ -n "$theme_option" ]] && options+=("$theme_option")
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
    && _zdx_fzf_nth_template_option "${options[@]}" "$@"; then
    terminal_options+=("$REPLY")
  fi

  FZF_DEFAULT_OPTS='' FZF_DEFAULT_OPTS_FILE='' FZF_DEFAULT_COMMAND='' \
    SHELL=/bin/sh fzf "${options[@]}" "$@" "${terminal_options[@]}"
}

# Runs one System picker in the terminal foreground and captures its
# selection privately: REPLY is the selection and the status is the picker's
# own, or 125 when the capture failed or was refused. The core
# _zdx_picker_capture owns the implementation; _sys_picker_capture below is its
# generated copy for a shell without the core.
_sys_fzf_capture() {
  local -a zpc_options=(
    --max-bytes 65536 --tag sys --noun System --error _sys_error
    --picker _sys_fzf --temp-root _sys_temp_parent_safe
  )
  if (( ${+functions[_zdx_picker_capture]} )); then
    _zdx_picker_capture "${zpc_options[@]}" -- "$@"
  else
    _sys_picker_capture "${zpc_options[@]}" -- "$@"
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
# Usage: _sys_picker_capture [--max-bytes N] [--write-limit] --tag TAG \
#          --noun TEXT --error FUNCTION --picker FUNCTION \
#          --temp-root FUNCTION -- [picker-argument...]
_sys_picker_capture() {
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

# --- Dispatch (case-based; arms ARE the allowlist) --------------------------

_sys_dispatch() {
  local -i _SYS_DISPATCH_CAPABILITIES_FRESH=0
  local -i _SYS_DISPATCH_CAPABILITIES_PENDING=1
  local command_name="${1:-}"
  (( $# > 0 )) && shift

  case "$command_name" in
    update-system)
      _sys_timed "sys:update-system" update-system "$@" ;;
    update-apt)
      _sys_timed "sys:update-apt" update-apt "$@" ;;
    update-brew)
      _sys_timed "sys:update-brew" update-brew "$@" ;;
    update-snap)
      _sys_timed "sys:update-snap" update-snap "$@" ;;
    update-gcloud)
      _sys_timed "sys:update-gcloud" update-gcloud "$@" ;;
    update-awscli)
      _sys_timed "sys:update-awscli" update-awscli "$@" ;;
    update-starship)
      _sys_timed "sys:update-starship" update-starship "$@" ;;
    update-fzf)
      _sys_timed "sys:update-fzf" update-fzf "$@" ;;
    update-omz)
      _sys_timed "sys:update-omz" update-omz "$@" ;;
    update-zsh-plugins)
      _sys_timed "sys:update-zsh-plugins" update-zsh-plugins "$@" ;;
    update-uv-system)
      _sys_timed "sys:update-uv-system" update-uv-system "$@" ;;
    update-pipx)
      _sys_timed "sys:update-pipx" update-pipx "$@" ;;
    update-node)
      _sys_timed "sys:update-node" update-node "$@" ;;
    update-rust)
      _sys_timed "sys:update-rust" update-rust "$@" ;;
    clean-system)
      _sys_timed "sys:clean-system" clean-system "$@" ;;
    clean-journal)
      _sys_timed "sys:clean-journal" clean-journal "$@" ;;
    clean-snaps)
      _sys_timed "sys:clean-snaps" clean-snaps "$@" ;;
    sys-info)
      _sys_timed "sys:sys-info" sys-info "$@" ;;
    sys-health)
      _sys_timed "sys:sys-health" sys-health "$@" ;;
    sys-wsl)
      _sys_timed "sys:sys-wsl" sys-wsl "$@" ;;
    sys-startup)
      _sys_timed "sys:sys-startup" sys-startup "$@" ;;
    sys-telemetry)
      _sys_timed "sys:sys-telemetry" sys-telemetry "$@" ;;
    sys-ports)
      _sys_timed "sys:sys-ports" sys-ports "$@" ;;
    sys-services)
      _sys_timed "sys:sys-services" sys-services "$@" ;;
    sys-processes)
      _sys_timed "sys:sys-processes" sys-processes "$@" ;;
    :)                  return 0 ;;
    *)
      _sys_error "Unknown command: $command_name"
      return 2
      ;;
  esac
}

typeset -g _SYS_COMMON_SOURCED=1
typeset -g +x _SYS_COMMON_SOURCED
