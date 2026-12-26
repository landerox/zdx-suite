#!/usr/bin/env zsh
# =============================================================================
# System Telemetry: bounded and validated local history inspection
# =============================================================================
#
# Loaded by sys-menu.zsh after sys-common.zsh.
# Safe to re-source; defines functions and configuration defaults only.
#

if [[ "${_SYS_TELEMETRY_SOURCED:-}" == 1 ]] \
  && (( ${+functions[_sys_telemetry_dir_safe]} )); then
  typeset -g +x _SYS_TELEMETRY_SOURCED
  return 0 2>/dev/null || exit 0
fi
unset _SYS_TELEMETRY_SOURCED

typeset -g SYS_TELEMETRY_MAX_READ_BYTES="${SYS_TELEMETRY_MAX_READ_BYTES:-5242880}"

_sys_telemetry_dir_safe() {
  local target_dir="$1"
  local home_abs="${HOME:A}"
  local relative_dir="${target_dir#$HOME/}"
  local current_dir="$HOME"
  local component

  [[ "$target_dir" == "$HOME"/* && -n "$relative_dir" ]] || return 1
  for component in "${(@s:/:)relative_dir}"; do
    [[ -n "$component" && "$component" != "." && "$component" != ".." ]] \
      || return 1
    current_dir+="/$component"
    [[ ! -L "$current_dir" ]] || return 1
    if [[ -e "$current_dir" ]]; then
      [[ -d "$current_dir" && -O "$current_dir" && -x "$current_dir" ]] || return 1
    fi
  done
  [[ "${target_dir:A}" == "$home_abs"/* ]]
}

_sys_telemetry_format_ms() {
  emulate -L zsh
  local MATCH MBEGIN MEND
  local -a match=() mbegin=() mend=()
  local LC_NUMERIC=C
  local milliseconds="${1:-}"
  if [[ ! "$milliseconds" =~ '^[0-9]+$' \
    || "$milliseconds" == 0[0-9]* \
    || ${#milliseconds} -gt 11 \
    || "$milliseconds" -gt 31536000000 ]]; then
    return 2
  fi

  local REPLY=""
  _sys_duration_label "$(( milliseconds / 1000.0 ))" || return $?
  print -rn -- "$REPLY"
}

# Status: 0 readable, 1 unsafe/unreadable, 2 invalid limit, 3 empty, 4 too large.
_sys_telemetry_validate_log() {
  emulate -L zsh
  local MATCH MBEGIN MEND
  local -a match=() mbegin=() mend=()
  local log_file="$1"
  local log_dir="${log_file:h}"
  local max_bytes="${SYS_TELEMETRY_MAX_READ_BYTES:-5242880}"

  [[ "$max_bytes" =~ '^[0-9]+$' \
    && "$max_bytes" != 0[0-9]* \
    && ${#max_bytes} -le 9 ]] \
    && (( max_bytes > 0 && max_bytes <= 134217728 )) || return 2
  _sys_telemetry_dir_safe "$log_dir" || return 1
  [[ -e "$log_file" ]] || return 3
  [[ -d "$log_dir" && ! -L "$log_dir" && -O "$log_dir" ]] || return 1
  [[ -f "$log_file" && ! -L "$log_file" \
    && -r "$log_file" && -O "$log_file" ]] || return 1
  [[ -s "$log_file" ]] || return 3

  local file_bytes
  file_bytes=$(command wc -c < "$log_file" 2>/dev/null) || return 1
  file_bytes="${file_bytes//[[:space:]]/}"
  [[ "$file_bytes" =~ '^[0-9]+$' && ${#file_bytes} -le 9 ]] || return 4
  (( file_bytes <= max_bytes )) || return 4
  return 0
}

_sys_telemetry_report_log_error() {
  local validation_code="$1"
  case "$validation_code" in
    1)
      _sys_error "Telemetry log must be a readable, user-owned regular file."
      ;;
    2)
      _sys_error "SYS_TELEMETRY_MAX_READ_BYTES must be between 1 and 134217728."
      ;;
    3)
      _sys_warn "No telemetry data found."
      _sys_dim "Enable telemetry with ZDX_TELEMETRY=1 in your configuration."
      ;;
    4)
      _sys_error "Telemetry log exceeds the configured read limit."
      _sys_dim "Current limit: ${SYS_TELEMETRY_MAX_READ_BYTES:-5242880} bytes."
      ;;
  esac
}

# stdout TSV: timestamp, suite, command, duration-ms, exit-code.
# Malformed or unsafe records are skipped without being rendered.
_sys_telemetry_records() {
  emulate -L zsh
  local MATCH MBEGIN MEND
  local -a match=() mbegin=() mend=()
  local log_file="$1"
  _sys_telemetry_validate_log "$log_file" || return $?

  # Only LF-terminated records are complete. This is a bounded read, not an
  # atomic snapshot against a concurrent replacement or append.
  local complete_lines=""
  complete_lines=$(command wc -l < "$log_file" 2>/dev/null) || return $?
  [[ "$complete_lines" =~ '^[[:space:]]*([0-9]+)[[:space:]]*$' ]] || return 1
  complete_lines="${match[1]}"
  (( ${#complete_lines} <= 9 && complete_lines <= 134217728 )) || return 1

  command awk -v complete_lines="$complete_lines" '
    # A record is one flat JSON object: plain member names and string,
    # number, true, false or null values. Members are read only from a line
    # with this complete grammar, so a broken object never yields a record.
    BEGIN {
      json_space = "[ \t\r]*"
      json_hex = "[0-9A-Fa-f]"
      json_name = "\"[^\"\\\\[:cntrl:]]*\""
      json_string = "\"([^\"\\\\[:cntrl:]]|\\\\[\"\\\\/bfnrt]|\\\\u" \
        json_hex json_hex json_hex json_hex ")*\""
      json_number = "-?(0|[1-9][0-9]*)([.][0-9]+)?([eE][-+]?[0-9]+)?"
      json_member = json_name json_space ":" json_space \
        "(" json_string "|" json_number "|true|false|null)"
      flat_object = "^[{]" json_space "(" json_member \
        "(" json_space "," json_space json_member ")*)?" json_space "[}]$"
    }

    function key_count(key, copy) {
      copy = $0
      return gsub("\"" key "\"[[:space:]]*:", "", copy)
    }

    function string_value(key, pattern, matched) {
      pattern = "\"" key "\"[[:space:]]*:[[:space:]]*\"[^\"]*\""
      if (!match($0, pattern)) return ""
      matched = substr($0, RSTART, RLENGTH)
      sub(/^[^:]*:[[:space:]]*"/, "", matched)
      sub(/"$/, "", matched)
      return matched
    }

    function number_value(key, pattern, matched) {
      pattern = "\"" key "\"[[:space:]]*:[[:space:]]*[0-9]+[[:space:]]*[,}]"
      if (!match($0, pattern)) return ""
      matched = substr($0, RSTART, RLENGTH)
      sub(/^[^:]*:[[:space:]]*/, "", matched)
      sub(/[[:space:]]*[,}]$/, "", matched)
      return matched
    }

    {
      if (NR > complete_lines) next
      if ($0 !~ flat_object) next
      if (key_count("suite") != 1 || key_count("command") != 1 \
          || key_count("duration_ms") != 1 || key_count("exit_code") != 1 \
          || key_count("timestamp") != 1) next
      suite = string_value("suite")
      command_name = string_value("command")
      duration = number_value("duration_ms")
      exit_code = number_value("exit_code")
      timestamp = string_value("timestamp")

      if (suite !~ /^[[:alnum:]_-]+$/ || length(suite) > 32) next
      if (command_name !~ /^[[:alnum:]_.:@+-]+$/ || length(command_name) > 96) next
      if (duration !~ /^[0-9]+$/ || duration ~ /^0[0-9]+$/ \
          || length(duration) > 11) next
      if (length(duration) == 11 && duration > 31536000000) next
      if (exit_code !~ /^[0-9]+$/ || exit_code ~ /^0[0-9]+$/ \
          || length(exit_code) > 3) next
      if (length(exit_code) == 3 && exit_code > 255) next
      if (timestamp !~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z$/) next

      printf "%s\t%s\t%s\t%s\t%s\n", \
        timestamp, suite, command_name, duration, exit_code
    }
  ' "$log_file" 2>/dev/null
}

_sys_telemetry_dashboard() {
  local log_file="$HOME/.config/zdx/telemetry.json"
  _sys_telemetry_validate_log "$log_file"
  local validation_code=$?
  if (( validation_code != 0 )); then
    _sys_telemetry_report_log_error "$validation_code"
    (( validation_code == 3 )) && return 0
    return 1
  fi

  local records_output
  records_output=$(_sys_telemetry_records "$log_file") || {
    _sys_action_failure "$?" "Unable to read the telemetry log."
    return $?
  }
  local -a telemetry_records=()
  [[ -n "$records_output" ]] \
    && telemetry_records=("${(@f)records_output}")
  if (( ${#telemetry_records} == 0 )); then
    _sys_warn "No valid telemetry records found."
    return 0
  fi

  local -A suite_counts=() suite_durations=()
  local -i total_runs=0 successful_runs=0 failed_runs=0 total_duration=0
  local record_line timestamp suite_name command_name duration_ms exit_code
  for record_line in "${telemetry_records[@]}"; do
    IFS=$'\t' read -r timestamp suite_name command_name duration_ms exit_code \
      <<< "$record_line"
    (( total_runs++ ))
    (( total_duration += duration_ms ))
    if (( exit_code == 0 )); then
      (( successful_runs++ ))
    else
      (( failed_runs++ ))
    fi
    (( suite_counts[$suite_name]++ ))
    (( suite_durations[$suite_name] += duration_ms ))
  done

  local success_rate
  # A dot for decimals, like the durations.
  LC_ALL=C printf -v success_rate '%.1f' $(( successful_runs * 100.0 / total_runs ))
  local -i average_duration=$(( total_duration / total_runs ))

  _sys_header "System Telemetry Dashboard"
  _sys_info "SUMMARY STATISTICS"
  _sys_label "Total Runs:" "$total_runs"
  _sys_label "Successful:" "$successful_runs"
  _sys_label "Failed:" "$failed_runs"
  _sys_label "Success Rate:" "${success_rate}%"
  _sys_label "Total Duration:" "$(_sys_telemetry_format_ms "$total_duration" || print -rn -- "unavailable")"
  _sys_label "Average:" "$(_sys_telemetry_format_ms "$average_duration" || print -rn -- "unavailable")"

  _sys_blank
  _sys_info "Suite Distribution"
  local distribution_suite
  local -i suite_count suite_duration percentage bar_length=20 filled empty
  local distribution_bar
  for distribution_suite in ${(ok)suite_counts}; do
    suite_count=${suite_counts[$distribution_suite]}
    suite_duration=${suite_durations[$distribution_suite]}
    percentage=$(( suite_count * 100 / total_runs ))
    filled=$(( suite_count * bar_length / total_runs ))
    empty=$(( bar_length - filled ))
    distribution_bar="$(_sys_repeat_char '█' "$filled")$(_sys_repeat_char '░' "$empty")"
    printf '  %-12s %s %3d%% (%d runs) · %s\n' \
      "$(_sys_display_escape "$distribution_suite")" \
      "$distribution_bar" "$percentage" "$suite_count" \
      "$(_sys_telemetry_format_ms "$suite_duration" || print -rn -- "unavailable")" >&2
  done

  _sys_blank
  _sys_info "Top Slowest Executions"
  local slow_output
  slow_output=$(printf '%s\n' "${telemetry_records[@]}" \
    | LC_ALL=C command sort -t $'\t' -k4,4nr \
    | command head -n 5)
  local -a slow_records=()
  [[ -n "$slow_output" ]] && slow_records=("${(@f)slow_output}")
  local -i display_index=0
  for record_line in "${slow_records[@]}"; do
    IFS=$'\t' read -r timestamp suite_name command_name duration_ms exit_code \
      <<< "$record_line"
    (( display_index++ ))
    printf '  %d. %s:%s · %s · exit %d · %s\n' \
      "$display_index" "$(_sys_display_escape "$suite_name")" \
      "$(_sys_display_escape "$command_name")" \
      "$(_sys_telemetry_format_ms "$duration_ms" || print -rn -- "unavailable")" "$exit_code" \
      "$(_sys_display_escape "$timestamp")" >&2
  done

  _sys_blank
  _sys_info "Recent Executions"
  local -i record_index recent_start=$(( ${#telemetry_records} - 4 ))
  (( recent_start < 1 )) && recent_start=1
  local result_label
  for (( record_index=${#telemetry_records}; record_index>=recent_start; record_index-- )); do
    record_line="${telemetry_records[record_index]}"
    IFS=$'\t' read -r timestamp suite_name command_name duration_ms exit_code \
      <<< "$record_line"
    result_label="success"
    (( exit_code != 0 )) && result_label="failure"
    printf '  [%s] %s:%s · %s · exit %d · %s\n' \
      "$result_label" "$(_sys_display_escape "$suite_name")" \
      "$(_sys_display_escape "$command_name")" \
      "$(_sys_telemetry_format_ms "$duration_ms" || print -rn -- "unavailable")" "$exit_code" \
      "$(_sys_display_escape "$timestamp")" >&2
  done
  return 0
}

_sys_telemetry_browse() {
  local REPLY
  if ! _sys_tool_available fzf; then
    _sys_error "fzf not found. Use 'sys-telemetry --dashboard' instead."
    return 1
  fi

  local log_file="$HOME/.config/zdx/telemetry.json"
  _sys_telemetry_validate_log "$log_file"
  local validation_code=$?
  if (( validation_code != 0 )); then
    _sys_telemetry_report_log_error "$validation_code"
    (( validation_code == 3 )) && return 0
    return 1
  fi

  local records_output
  records_output=$(_sys_telemetry_records "$log_file") || {
    _sys_action_failure "$?" "Unable to read the telemetry log."
    return $?
  }
  local -a telemetry_records=()
  [[ -n "$records_output" ]] \
    && telemetry_records=("${(@f)records_output}")
  if (( ${#telemetry_records} == 0 )); then
    _sys_warn "No valid telemetry records found."
    return 0
  fi

  local -a browser_records=()
  local -i record_index
  local record_line timestamp suite_name command_name duration_ms exit_code
  local result_label duration_label display_label
  for (( record_index=${#telemetry_records}; record_index>=1; record_index-- )); do
    record_line="${telemetry_records[record_index]}"
    IFS=$'\t' read -r timestamp suite_name command_name duration_ms exit_code \
      <<< "$record_line"
    result_label="ok"
    (( exit_code != 0 )) && result_label="failed"
    duration_label=$(_sys_telemetry_format_ms "$duration_ms" || print -rn -- "unavailable")
    display_label="[$result_label] $timestamp [$suite_name] $command_name ($duration_label)"
    browser_records+=(
      "$display_label"$'\t'"$timestamp"$'\t'"$suite_name"$'\t'"$command_name"$'\t'"$duration_ms"$'\t'"$exit_code"$'\t'"$duration_label"
    )
  done

  local selected_record=""
  local -i select_rc=0
  _sys_fzf_capture \
    --delimiter=$'\t' \
    --with-nth=1 \
    --prompt='Telemetry history > ' \
    --header='Read-only history browser; Esc returns' \
    --preview='printf "Execution details\n\n  Timestamp: %s\n  Suite: %s\n  Command: %s\n  Duration: %s\n  Exit code: %s\n" {2} {3} {4} {7} {6}' \
    --preview-window='right:50%:wrap,<120(down:7:wrap)' \
    < <(printf '%s\n' "${browser_records[@]}") || select_rc=$?
  selected_record="$REPLY"
  if (( select_rc == 1 || select_rc == 130 )); then
    return 0
  elif (( select_rc != 0 )); then
    _sys_error \
      "fzf failed while browsing telemetry history (status $select_rc)."
    return 1
  fi
  [[ -n "$selected_record" ]] || return 0
  (( ${browser_records[(Ie)$selected_record]} > 0 )) || {
    _sys_error "The selected telemetry record was not in the browser snapshot."
    return 1
  }
  return 0
}

# REPLY: the canonical telemetry directory below HOME. Clearing follows the
# core writer's rule: no component is a link, HOME and each existing directory
# below it belongs to the current user, no other user can write it, and every
# ancestor of HOME is trusted. The core check applies when it
# is loaded; the suite's own copy keeps the rule when it is sourced directly.
_sys_telemetry_state_dir() {
  emulate -L zsh
  unsetopt force_float
  zmodload -F zsh/stat b:zstat 2>/dev/null || return 1
  if (( ${+functions[_zdx_telemetry_dir_safe]} )); then
    _zdx_telemetry_dir_safe "$@"
    return
  fi

  local target_dir="${1-}" home_abs="" relative_dir="" current_dir=""
  local component=""
  local -A directory_state=()
  REPLY=""
  [[ "$HOME" == /* && "$HOME" == "${HOME:a}" \
    && "$target_dir" == "${target_dir:a}" ]] || return 1
  _sys_temp_parent_safe "$HOME" || return 1
  home_abs="$REPLY"
  REPLY=""
  [[ "$home_abs" != / ]] \
    && zstat -LH directory_state -- "$home_abs" 2>/dev/null \
    && (( directory_state[uid] == EUID )) \
    && _sys_owner_only_write "${directory_state[uid]}" \
      "${directory_state[gid]}" "${directory_state[mode]}" || return 1
  if [[ "$target_dir" == "$HOME"/* ]]; then
    relative_dir="${target_dir#"$HOME"/}"
  elif [[ "$target_dir" == "$home_abs"/* ]]; then
    relative_dir="${target_dir#"$home_abs"/}"
  else
    return 1
  fi
  [[ -n "$relative_dir" ]] || return 1
  current_dir="$home_abs"
  for component in "${(@s:/:)relative_dir}"; do
    [[ -n "$component" && "$component" != . && "$component" != .. ]] \
      || return 1
    current_dir+="/$component"
    [[ ! -L "$current_dir" ]] || return 1
    if [[ -e "$current_dir" ]]; then
      directory_state=()
      [[ -d "$current_dir" ]] \
        && zstat -LH directory_state -- "$current_dir" 2>/dev/null \
        && (( directory_state[uid] == EUID )) \
        && _sys_owner_only_write "${directory_state[uid]}" \
          "${directory_state[gid]}" "${directory_state[mode]}" || return 1
    fi
  done
  [[ "${target_dir:A}" == "$home_abs"/* ]] || return 1
  REPLY="${target_dir:A}"
}

# REPLY: device:inode:mode:uid[:nlink]; reply: size, mtime, ctime. KIND is
# directory, private-directory, file or stage, each under the core writer's
# object rule. The suite's own copy applies when the core is not loaded.
_sys_telemetry_state_snapshot() {
  emulate -L zsh
  unsetopt force_float
  zmodload -F zsh/stat b:zstat 2>/dev/null || return 1
  if (( ${+functions[_zdx_telemetry_snapshot]} )); then
    _zdx_telemetry_snapshot "$@"
    return
  fi

  local target="${1-}" kind="${2-}"
  local -A state=()
  REPLY=""
  reply=()
  [[ ! -L "$target" ]] \
    && zstat -LH state -- "$target" 2>/dev/null \
    && (( state[uid] == EUID )) || return 1
  case "$kind" in
    directory|private-directory)
      (( (state[mode] & 8#170000) == 8#040000 )) \
        && _sys_owner_only_write "${state[uid]}" "${state[gid]}" \
          "${state[mode]}" || return 1
      if [[ "$kind" == private-directory ]]; then
        (( (state[mode] & 8#777) == 8#700 )) || return 1
      fi
      ;;
    file|stage)
      (( (state[mode] & 8#170000) == 8#100000 \
        && state[nlink] == 1 && (state[mode] & 8#077) == 0 )) \
        && [[ -r "$target" ]] || return 1
      if [[ "$kind" == stage ]]; then
        (( (state[mode] & 8#777) == 8#600 )) || return 1
      fi
      ;;
    *) return 1 ;;
  esac
  REPLY="${state[device]}:${state[inode]}:${state[mode]}:${state[uid]}"
  [[ "$kind" == file || "$kind" == stage ]] && REPLY+=":${state[nlink]}"
  reply=("${state[size]}" "${state[mtime]}" "${state[ctime]}")
}

# REPLY: device:inode of a regular log that the current user owns. Clearing
# replaces the name, so a log that the writer refuses for its mode or its
# hard links can still be cleared; a link or another user's file cannot.
_sys_telemetry_log_identity() {
  emulate -L zsh
  unsetopt force_float
  zmodload -F zsh/stat b:zstat 2>/dev/null || return 1
  local log_file="${1-}"
  local -A log_state=()
  REPLY=""
  [[ ! -L "$log_file" ]] \
    && zstat -LH log_state -- "$log_file" 2>/dev/null \
    && (( (log_state[mode] & 8#170000) == 8#100000 \
      && log_state[uid] == EUID )) || return 1
  REPLY="${log_state[device]}:${log_state[inode]}"
}

_sys_telemetry_clear() {
  local assume_yes="${1:-0}"
  local dry_run="${2:-0}"
  local literal_dir="$HOME/.config/zdx"
  local unsafe_path="Telemetry path must stay in user-owned directories, without links, that no other user can write."
  local REPLY="" log_dir="" log_file="" log_identity=""
  local -a reply=()

  _sys_telemetry_state_dir "$literal_dir" || {
    _sys_error "$unsafe_path"
    return 1
  }
  log_dir="$REPLY"
  log_file="$log_dir/telemetry.json"
  if [[ -L "$log_file" ]]; then
    _sys_error "Telemetry log must be a user-owned regular file, not a link."
    return 1
  fi
  if [[ ! -e "$log_file" ]]; then
    # A directory that cannot be searched hides the log; it is not empty.
    _sys_telemetry_dir_safe "$literal_dir" || {
      _sys_error "Unable to inspect the telemetry log safely."
      return 1
    }
    _sys_info "Telemetry log is already empty."
    return 0
  fi

  if [[ ! -f "$log_file" || ! -O "$log_file" ]]; then
    _sys_error "Telemetry log must be a user-owned regular file, not a link."
    return 1
  fi

  _sys_telemetry_log_identity "$log_file" || {
    _sys_error "Unable to inspect the telemetry log safely."
    return 1
  }
  log_identity="$REPLY"

  local file_bytes
  file_bytes=$(command wc -c < "$log_file" 2>/dev/null) || return 1
  file_bytes="${file_bytes//[[:space:]]/}"
  local scope display_log="$literal_dir/telemetry.json"
  [[ -n "$HOME" && "$HOME" != / && "$display_log" == "$HOME"/* ]] \
    && display_log="~/${display_log#"$HOME"/}"
  display_log=$(_sys_display_escape "$display_log")
  local display_lock="${display_log:h}/.telemetry.lock"
  _sys_count_noun 1 log
  scope="$REPLY"
  _sys_header "Telemetry Clear Plan"
  _sys_table $'#\tLog' "1"$'\t'"$display_log"
  _sys_count_noun "$file_bytes" byte || return 1
  _sys_label "Current size:" "$REPLY"

  if (( dry_run )); then
    _sys_info "Dry run: 1 planned; nothing was cleared."
    return 0
  fi

  if (( ! assume_yes )); then
    if [[ ! -t 0 || ! -t 2 ]]; then
      _sys_error "Non-interactive telemetry clearing requires --yes."
      return 1
    fi
    local -i confirmation_rc=0
    _sys_confirm "Clear $scope?" || confirmation_rc=$?
    case "$confirmation_rc" in
      0) ;;
      1) _sys_info "Cancelled: nothing was cleared."; return 0 ;;
      130|143) return "$confirmation_rc" ;;
      *) return 1 ;;
    esac
  fi

  local lock_dir="$log_dir/.telemetry.lock"
  local not_staged="Unable to stage and verify the telemetry replacement; the log was not cleared."
  local previous_umask
  previous_umask=$(umask)
  local clear_tmp="" directory_id="" lock_id="" stage_id="" published_id=""
  local -i lock_held=0 clear_rc=0

  {
    umask 077
    _sys_telemetry_state_dir "$literal_dir" \
      && [[ "$REPLY" == "$log_dir" ]] \
      && _sys_telemetry_state_snapshot "$log_dir" directory || {
        _sys_error "$unsafe_path"
        return 1
      }
    # A core writer makes the directory private before it asks for the lock,
    # so its mode is no identity; each snapshot checks who can write to it.
    directory_id="${REPLY%:*:*}"

    command mkdir -- "$lock_dir" 2>/dev/null || {
      _sys_error "Telemetry is busy; try again."
      return 1
    }
    lock_held=1
    _sys_telemetry_state_snapshot "$lock_dir" private-directory || {
      _sys_error "$not_staged"
      return 1
    }
    lock_id="$REPLY"

    _sys_telemetry_log_identity "$log_file" || {
      _sys_error "Telemetry log changed before it could be cleared."
      return 1
    }
    if [[ "$REPLY" != "$log_identity" ]]; then
      _sys_error "Telemetry log identity changed; refusing to clear it."
      return 1
    fi

    clear_tmp=$(command mktemp "$log_dir/.telemetry-clear.XXXXXX" 2>/dev/null) \
      && [[ "${clear_tmp:h}" == "$log_dir" \
        && "${clear_tmp:t}" == .telemetry-clear.?????? ]] \
      && _sys_telemetry_state_snapshot "$clear_tmp" stage \
      && (( reply[1] == 0 )) || {
        _sys_error "$not_staged"
        return 1
      }
    stage_id="$REPLY"
    command chmod -- 600 "$clear_tmp" 2>/dev/null \
      && _sys_telemetry_state_snapshot "$clear_tmp" stage \
      && [[ "$REPLY" == "$stage_id" ]] || {
        _sys_error "$not_staged"
        return 1
      }

    # The core writer uses this same mkdir lock. Publication replaces a name,
    # so every identity is checked again first; a process of the same user
    # can still race the final rename.
    _sys_telemetry_state_dir "$literal_dir" \
      && [[ "$REPLY" == "$log_dir" ]] \
      && _sys_telemetry_state_snapshot "$log_dir" directory \
      && [[ "${REPLY%:*:*}" == "$directory_id" ]] \
      && _sys_telemetry_state_snapshot "$lock_dir" private-directory \
      && [[ "$REPLY" == "$lock_id" ]] \
      && _sys_telemetry_log_identity "$log_file" \
      && [[ "$REPLY" == "$log_identity" ]] \
      && _sys_telemetry_state_snapshot "$clear_tmp" stage \
      && [[ "$REPLY" == "$stage_id" ]] \
      && (( reply[1] == 0 )) || {
        _sys_error "$not_staged"
        return 1
      }
    published_id="$stage_id"
    command mv -f -- "$clear_tmp" "$log_file" 2>/dev/null || {
      _sys_error "$not_staged"
      return 1
    }
    clear_tmp="" stage_id=""
    _sys_telemetry_state_snapshot "$log_file" stage \
      && [[ "$REPLY" == "$published_id" ]] \
      && (( reply[1] == 0 )) || {
        _sys_error "The replaced telemetry log could not be verified."
        return 1
      }
    _sys_success "$display_log cleared."
  } always {
    clear_rc=$?
    # Remove only the stage and the lock that are still this run's own.
    if [[ -n "$directory_id" ]] \
      && _sys_telemetry_state_dir "$literal_dir" \
      && [[ "$REPLY" == "$log_dir" ]] \
      && _sys_telemetry_state_snapshot "$log_dir" directory \
      && [[ "${REPLY%:*:*}" == "$directory_id" ]]; then
      if [[ -n "$clear_tmp" && -n "$stage_id" ]] \
        && _sys_telemetry_state_snapshot "$clear_tmp" stage \
        && [[ "$REPLY" == "$stage_id" ]]; then
        command rm -f -- "$clear_tmp" 2>/dev/null
      fi
      if [[ -n "$lock_id" ]] \
        && _sys_telemetry_state_snapshot "$lock_dir" private-directory \
        && [[ "$REPLY" == "$lock_id" ]] \
        && command rmdir -- "$lock_dir" 2>/dev/null; then
        lock_held=0
      fi
    fi
    if (( lock_held )); then
      _sys_warn "The telemetry lock was left in place: $display_lock"
      _sys_dim "Remove it after confirming that no telemetry writer or clearer is active."
      clear_rc=1
    fi
    umask "$previous_umask"
  }

  (( clear_rc == 0 )) || return "$clear_rc"
  _sys_success "Telemetry clear completed: $scope cleared."
  return 0
}

_sys_telemetry_usage() {
  print -u2 -r -- 'Usage:'
  print -u2 -r -- '  sys-telemetry              Interactive dashboard, browser, and clear menu'
  print -u2 -r -- '  sys-telemetry --dashboard  Display validated local statistics'
  print -u2 -r -- '  sys-telemetry --browse     Browse validated history via fzf'
  print -u2 -r -- '  sys-telemetry --clear [--dry-run] [-y|--yes]'
  print -u2 -r -- '                              Safely replace the local log with an empty file'
  print -u2 -r -- '  sys-telemetry -h|--help'
  print -u2 -r -- ''
  print -u2 -r -- 'Dashboard and browse are read-only. --clear remains a confirmed mutation.'
}

# stdout records: label|command|description
_sys_telemetry_menu_rows_build() {
  _sys_menu_section \
    "Telemetry Analytics" \
    "Inspect validated local history or clear it explicitly." || return $?
  _sys_menu_entry \
    "View Dashboard" "--dashboard" \
    "Display read-only aggregate statistics." || return $?
  _sys_menu_entry \
    "Browse History" "--browse" \
    "Search validated records without exposing raw JSON." || return $?
  _sys_menu_entry \
    "Clear Log File" "--clear" \
    "Replace the validated log after explicit confirmation." || return $?
}

sys-telemetry() {
  emulate -L zsh
  case "${1:-}" in
    -h|--help)
      (( $# == 1 )) || {
        _sys_error "--help must be the only argument."
        return 2
      }
      _sys_telemetry_usage
      return 0
      ;;
    --dashboard)
      (( $# == 1 )) || {
        _sys_error "--dashboard must be the only argument."
        return 2
      }
      _sys_telemetry_dashboard
      return $?
      ;;
    --browse)
      (( $# == 1 )) || {
        _sys_error "--browse must be the only argument."
        return 2
      }
      _sys_telemetry_browse
      return $?
      ;;
    --clear)
      shift
      local -i assume_yes=0 dry_run=0
      while (( $# )); do
        case "$1" in
          -y|--yes)    assume_yes=1 ;;
          --dry-run)   dry_run=1 ;;
          *)
            _sys_unexpected_argument sys-telemetry "$1"
            return 2
            ;;
        esac
        shift
      done
      _sys_telemetry_clear "$assume_yes" "$dry_run"
      return $?
      ;;
    "")
      (( $# == 0 )) || {
        _sys_error "sys-telemetry accepts no positional arguments."
        return 2
      }
      ;;
    *)
      _sys_unexpected_argument sys-telemetry "$1"
      return 2
      ;;
  esac

  if ! _sys_tool_available fzf; then
    _sys_error "fzf not found. Use a direct sys-telemetry flag instead."
    return 1
  fi

  local REPLY
  local rows_output=""
  local -a options=() start_options=()
  local selected_record="" action_name=""
  local -i select_rc=0 action_rc=0 section_row=0
  while true; do
    rows_output=$(_sys_telemetry_menu_rows_build) || return $?
    options=("${(@f)rows_output}")

    # As in sys-menu, the cursor starts on the first action, and a selected
    # section row reopens the menu on the first action below it.
    start_options=()
    if typeset -f _zdx_fzf_start_row_option &>/dev/null \
      && _zdx_fzf_start_row_option --after "$section_row" "${options[@]}"; then
      start_options=("$REPLY")
    elif (( section_row )); then
      return 0
    fi

    select_rc=0
    _sys_fzf_capture \
      --height=50% \
      --prompt='sys telemetry > ' \
      --header='Local command history'\
$'\n''Type to filter | Enter run | Esc cancel | Ctrl-/ details' \
      --bind='ctrl-/:toggle-preview' \
      --preview='case {2} in :) printf "%s\n" {3} ;; *) printf "Command: sys-telemetry %s\n\n%s\n" {2} {3} ;; esac' \
      "${start_options[@]}" \
      < <(printf '%s\n' "${options[@]}") || select_rc=$?
    selected_record="$REPLY"
    if (( select_rc == 1 || select_rc == 130 )); then
      return 0
    elif (( select_rc != 0 )); then
      _sys_error \
        "fzf failed while opening the telemetry menu (status $select_rc)."
      return 1
    fi
    [[ -n "$selected_record" ]] || return 0
    (( ${options[(Ie)$selected_record]} > 0 )) || {
      _sys_error "The selected telemetry action was not in the menu snapshot."
      return 1
    }

    action_name="${${selected_record#*|}%%|*}"
    if [[ "$action_name" == ":" ]]; then
      section_row=${options[(Ie)$selected_record]}
      continue
    fi
    section_row=0

    action_rc=0
    case "$action_name" in
      --dashboard) _sys_telemetry_dashboard || action_rc=$? ;;
      --browse)    _sys_telemetry_browse || action_rc=$? ;;
      --clear)     _sys_telemetry_clear || action_rc=$? ;;
      *)
        _sys_error "Invalid telemetry action returned by fzf."
        return 1
        ;;
    esac

    (( action_rc == 0 )) || return $action_rc
    [[ -t 0 ]] || return 0
    _sys_dim "Press any key to return to the Telemetry menu..."
    read -k1 || return $?
  done
}

typeset -g _SYS_TELEMETRY_SOURCED=1
typeset -g +x _SYS_TELEMETRY_SOURCED
