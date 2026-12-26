#!/usr/bin/env zsh
# =============================================================================
# System Shell Diagnostics: Zsh startup timing and profiling
# =============================================================================
#
# Loaded by sys-menu.zsh after sys-common.zsh and sys-diag.zsh.
# Safe to re-source; defines functions only.
#

if [[ "${_SYS_SHELL_DIAG_SOURCED:-}" == 1 ]] \
  && (( ${+functions[_sys_startup_usage]} )); then
  typeset -g +x _SYS_SHELL_DIAG_SOURCED
  return 0 2>/dev/null || exit 0
fi
unset _SYS_SHELL_DIAG_SOURCED

# --- Zsh startup diagnostics ------------------------------------------------

_sys_startup_usage() {
  print -u2 -r -- 'Usage: sys-startup [-h|--help]'
  print -u2 -r -- 'Benchmark and profile the current interactive Zsh startup.'
  print -u2 -r -- \
    'Warning: startup files run in isolated subprocesses and may have external side effects.'
}

# REPLY: monotonic uptime where Linux exposes it, otherwise a portable
# high-resolution wall-clock value. Callers must reject a regressing fallback.
_sys_diag_clock_seconds() {
  emulate -L zsh
  local MATCH MBEGIN MEND
  local -a match=() mbegin=() mend=()
  REPLY=""

  if [[ -r /proc/uptime ]]; then
    local uptime_seconds="" ignored=""
    IFS=' ' read -r uptime_seconds ignored < /proc/uptime || return 1
    [[ "$uptime_seconds" =~ '^[0-9]+([.][0-9]+)?$' ]] || return 1
    REPLY="$uptime_seconds"
    return 0
  fi

  zmodload zsh/datetime 2>/dev/null || return 1
  [[ "$EPOCHREALTIME" =~ '^[0-9]+([.][0-9]+)?$' ]] || return 1
  REPLY="$EPOCHREALTIME"
}

# stdout: elapsed milliseconds for one interactive startup of <zsh-program>.
# Usage: _sys_diag_measure_startup_once <zsh-program>
_sys_diag_measure_startup_once() {
  local -F started_at finished_at elapsed_ms
  local collection_rc
  # The child must see the same effective directory as the profiling pass
  # even when the caller's ZDOTDIR is a shell-local parameter.
  if (( ${+ZDOTDIR} )); then
    local -x ZDOTDIR="$ZDOTDIR"
  fi
  _sys_diag_clock_seconds || return 1
  started_at=$REPLY
  # 'exit 0', not a bare 'exit'. A bare exit leaves with the status of the
  # last command run before it, which here is whatever the interactive startup
  # files happened to evaluate last -- commonly a false conditional in
  # /etc/zsh/zshrc or a user rc. That status is unrelated to whether the
  # startup completed, and treating it as a probe failure discards a perfectly
  # good measurement. Only a real timeout or spawn failure should be non-zero.
  _sys_run_with_timeout 15 "$1" -i -c 'exit 0' </dev/null >/dev/null 2>&1
  collection_rc=$?
  (( collection_rc == 0 )) || return $collection_rc
  _sys_diag_clock_seconds || return 1
  finished_at=$REPLY
  (( finished_at >= started_at )) || return 1

  elapsed_ms=$(( (finished_at - started_at) * 1000 ))
  printf '%.0f\n' "$elapsed_ms"
}

# REPLY: the .zshrc that an interactive Zsh started from this shell reads, so
# the profile and the hints describe the startup that the samples time. Zsh
# takes its startup files from ZDOTDIR whenever that parameter is set, even to
# an empty value, and from HOME otherwise.
_sys_diag_startup_zshrc() {
  REPLY="${ZDOTDIR-$HOME}/.zshrc"
  # Zsh resolves a relative ZDOTDIR from its working directory. The prefix
  # keeps such a path a file operand: never an option or an awk assignment.
  [[ "$REPLY" == /* || "$REPLY" == ./* || "$REPLY" == ../* ]] \
    || REPLY="./$REPLY"
  return 0
}

# REPLY: <zshrc-file> as messages name it: relative to ~ below the home
# directory, with control characters made visible.
_sys_diag_startup_zshrc_label() {
  REPLY="${1:-}"
  if [[ -n "$HOME" && "$HOME" != / && "$REPLY" == "$HOME"/* ]]; then
    REPLY="~/${REPLY#"$HOME"/}"
  fi
  REPLY="${(V)REPLY}"
  return 0
}

# stdout: zprof report generated while <zsh-program> explicitly sources
# <zshrc-file>, by default the effective .zshrc. Status 3 when that file is not
# readable.
# Usage: _sys_diag_profile_startup <zsh-program> [<zshrc-file>]
_sys_diag_profile_startup() {
  local REPLY="" zsh_program="${1:-}" zshrc_file="${2:-}"
  if [[ -z "$zshrc_file" ]]; then
    _sys_diag_startup_zshrc
    zshrc_file="$REPLY"
  fi
  [[ -r "$zshrc_file" ]] || return 3

  if (( ${+ZDOTDIR} )); then
    local -x ZDOTDIR="$ZDOTDIR"
  fi
  # A daemon that the startup file leaves running inherits the null device, not
  # the captured stdout, so it cannot hold the reader or add to the report.
  ZDX_PROFILE_ZSHRC="$zshrc_file" _sys_run_bounded_probe 15 1048576 \
    "$zsh_program" -dfi -c '
    zmodload zsh/zprof || exit 1
    source "$ZDX_PROFILE_ZSHRC" >/dev/null
    profile_rc=$?
    (( profile_rc == 130 || profile_rc == 143 )) && exit $profile_rc
    zprof
  ' </dev/null 2>/dev/null
}

# Usage: _sys_diag_render_startup_hints [<zshrc-file>]
_sys_diag_render_startup_hints() {
  emulate -L zsh
  local MATCH MBEGIN MEND
  local -a match=() mbegin=() mend=()
  local REPLY="" zshrc_file="${1:-}"
  if [[ -z "$zshrc_file" ]]; then
    _sys_diag_startup_zshrc
    zshrc_file="$REPLY"
  fi
  [[ -r "$zshrc_file" ]] || {
    _sys_diag_startup_zshrc_label "$zshrc_file"
    _sys_dim "No readable $REPLY found for slowdown hints."
    return 0
  }

  if command grep -q 'nvm\.sh' "$zshrc_file" 2>/dev/null; then
    _sys_warn "nvm detected — consider a lazy loader or a faster version manager"
  fi

  local plugin_count
  # Count words in the first uncommented plugins=( ... ) assignment, which
  # can open and close on one line or span several.
  plugin_count=$(command awk '
    {
      line = $0
      sub(/#.*/, "", line)
      if (!started) {
        if (line !~ /^[[:space:]]*plugins=[(]/) next
        sub(/^[[:space:]]*plugins=[(]/, "", line)
        started = 1
      }
      closing = index(line, ")")
      if (closing) line = substr(line, 1, closing - 1)
      count += split(line, words)
      if (closing) { print count; exit }
    }
    END { if (started && !closing) print count }
  ' "$zshrc_file" 2>/dev/null)
  plugin_count="${plugin_count//[[:space:]]/}"
  if [[ "$plugin_count" =~ '^[0-9]+$' ]]; then
    if (( plugin_count > 15 )); then
      _sys_warn "$plugin_count Oh My Zsh plugins loaded — consider reducing"
    else
      _sys_dim "$plugin_count Oh My Zsh plugins detected"
    fi
  fi

  command grep -q 'pyenv init' "$zshrc_file" 2>/dev/null \
    && _sys_warn "pyenv init detected — consider lazy loading"
  command grep -q 'rbenv init' "$zshrc_file" 2>/dev/null \
    && _sys_warn "rbenv init detected — consider lazy loading"
  command grep -Eq 'conda (init|activate)' "$zshrc_file" 2>/dev/null \
    && _sys_warn "conda initialization detected — consider lazy loading"
  return 0
}

sys-startup() {
  emulate -L zsh
  local MATCH MBEGIN MEND
  local -a match=() mbegin=() mend=() reply=()
  case "${1:-}" in
    -h|--help)
      (( $# == 1 )) || {
        _sys_error "--help must be the only argument."
        return 2
      }
      _sys_startup_usage
      return 0
      ;;
    "")
      (( $# == 0 )) || {
        _sys_error "sys-startup accepts no positional arguments."
        return 2
      }
      ;;
    *)
      _sys_unexpected_argument sys-startup "$1"
      return 2
      ;;
  esac

  # Resolved once: every sample and the profile run the same program.
  local REPLY="" zsh_program="" zshrc_file="" zshrc_label=""
  _sys_tool_program zsh || {
    _sys_error "The startup benchmark requires zsh${reply[1]:+, not a ${reply[1]}}."
    return 1
  }
  zsh_program="$REPLY"

  # Resolved once: the profile and the hints read the same file.
  _sys_diag_startup_zshrc
  zshrc_file="$REPLY"
  _sys_diag_startup_zshrc_label "$zshrc_file"
  zshrc_label="$REPLY"

  _sys_header "Zsh Startup Time Analysis"
  _sys_warn \
    "This benchmark runs startup files in up to 11 isolated Zsh subprocesses; their usual external side effects may still occur."
  local -i run_count=10 successful_runs=0 total_ms=0 minimum_ms=0 maximum_ms=0
  local -i run_index measurement_ms
  local measurement collection_rc
  _sys_info "Measuring startup time ($run_count runs)..."

  for (( run_index = 1; run_index <= run_count; run_index++ )); do
    measurement=$(_sys_diag_measure_startup_once "$zsh_program")
    collection_rc=$?
    # An interruption ends the run: every later sample and the profile pass
    # would execute the startup files again after the cancellation.
    if (( collection_rc == 130 || collection_rc == 143 )); then
      _sys_error "Startup benchmark interrupted (status $collection_rc)."
      return $collection_rc
    fi
    if (( collection_rc != 0 )) || [[ ! "$measurement" =~ '^[0-9]+$' ]]; then
      _sys_warn "Startup measurement $run_index failed (status $collection_rc)"
      continue
    fi

    measurement_ms=$measurement
    (( successful_runs++ ))
    (( total_ms += measurement_ms ))
    if (( successful_runs == 1 || measurement_ms < minimum_ms )); then
      minimum_ms=$measurement_ms
    fi
    (( measurement_ms > maximum_ms )) && maximum_ms=$measurement_ms
  done

  if (( successful_runs == 0 )); then
    _sys_error "Unable to complete any startup measurements."
    return 1
  fi

  local -i average_ms=$(( total_ms / successful_runs ))
  _sys_blank
  _sys_label "Average:" "${average_ms}ms"
  _sys_label "Minimum:" "${minimum_ms}ms"
  _sys_label "Maximum:" "${maximum_ms}ms"
  _sys_label "Samples:" "$successful_runs/$run_count"

  if (( average_ms < 200 )); then
    _sys_success "Startup is fast (< 200ms)"
  elif (( average_ms < 500 )); then
    _sys_warn "Startup is moderate (${average_ms}ms)"
  else
    _sys_error "Startup is slow (${average_ms}ms)"
  fi

  _sys_blank
  _sys_info "Profiling $zshrc_label with zprof..."
  local profile_output
  profile_output=$(_sys_diag_profile_startup "$zsh_program" "$zshrc_file")
  local profile_rc=$?
  if (( profile_rc == 130 || profile_rc == 143 )); then
    _sys_error "Startup profile interrupted (status $profile_rc)."
    return $profile_rc
  fi
  if (( profile_rc == 0 )) && [[ -n "$profile_output" ]]; then
    local -a profile_lines=()
    [[ -n "$profile_output" ]] && profile_lines=("${(@f)profile_output}")
    local -i profile_limit=${#profile_lines}
    (( profile_limit > 25 )) && profile_limit=25
    for (( run_index = 1; run_index <= profile_limit; run_index++ )); do
      _sys_dim "$(_sys_display_escape "${profile_lines[run_index]}")"
    done
  elif (( profile_rc == 3 )); then
    _sys_dim "No readable $zshrc_label found for profiling."
  else
    _sys_dim "Could not capture zprof output from the isolated profile run."
  fi

  _sys_blank
  _sys_info "Checking for common slowdowns..."
  _sys_diag_render_startup_hints "$zshrc_file"
  return 0
}

typeset -g _SYS_SHELL_DIAG_SOURCED=1
typeset -g +x _SYS_SHELL_DIAG_SOURCED
