#!/usr/bin/env zsh
# =============================================================================
# System macOS Adapter: Darwin capability probes and typed collectors
# =============================================================================
#
# Loaded by sys-menu.zsh after sys-common.zsh and sys-capabilities.zsh.
# Safe to re-source; defines private read-only probes and typed collectors.
#

if [[ "${_SYS_MACOS_ADAPTER_SOURCED:-}" == 1 ]] \
  && (( ${+functions[_sys_macos_package_manager]} )); then
  typeset -g +x _SYS_MACOS_ADAPTER_SOURCED
  return 0 2>/dev/null || exit 0
fi
unset _SYS_MACOS_ADAPTER_SOURCED

_sys_macos_package_manager() {
  if command -v brew &>/dev/null; then
    print -r -- "brew"
  elif command -v softwareupdate &>/dev/null; then
    print -r -- "softwareupdate"
  else
    print -r -- "unavailable"
  fi
}

_sys_macos_os_updates_backend() {
  if command -v softwareupdate &>/dev/null; then
    print -r -- "softwareupdate"
  else
    print -r -- "unavailable"
  fi
}

_sys_macos_service_manager() {
  if command -v launchctl &>/dev/null; then
    print -r -- "launchd"
  else
    print -r -- "unavailable"
  fi
}

_sys_macos_process_backend() {
  if command -v ps &>/dev/null; then
    print -r -- "bsd-ps"
  else
    print -r -- "unavailable"
  fi
}

_sys_macos_ports_backend() {
  if command -v lsof &>/dev/null; then
    print -r -- "lsof"
  else
    print -r -- "unavailable"
  fi
}

# stdout: one human-readable operating-system name.
_sys_macos_diag_os_name() {
  local product_name product_version build_version
  product_name=$(
    _sys_run_native_probe 3 65536 sw_vers -productName 2>/dev/null
  ) \
    || product_name="macOS"
  product_version=$(
    _sys_run_native_probe 3 65536 sw_vers -productVersion 2>/dev/null
  ) \
    || product_version=""
  build_version=$(
    _sys_run_native_probe 3 65536 sw_vers -buildVersion 2>/dev/null
  ) \
    || build_version=""

  local os_name="$product_name"
  [[ -n "$product_version" ]] && os_name+=" $product_version"
  [[ -n "$build_version" ]] && os_name+=" ($build_version)"
  print -r -- "$os_name"
}

# stdout TSV: total-bytes, available-bytes, swap-total-bytes, swap-free-bytes.
# Unavailable optional swap numbers use nonempty "unknown" fields.
_sys_macos_diag_memory_record() {
  local total_bytes vm_output page_size available_pages
  local swap_output swap_record swap_total_bytes swap_free_bytes

  total_bytes=$(
    _sys_run_native_probe 3 65536 sysctl -n hw.memsize 2>/dev/null
  ) || return 1
  local REPLY
  _sys_normalize_uint "$total_bytes" || return 1
  total_bytes="$REPLY"

  # kern.memorystatus_level is the kernel's available-memory percentage, the
  # value macOS memory pressure reporting uses. Free, inactive, and
  # speculative pages ignore compressed and purgeable memory, so they serve
  # only as the fallback.
  local -i available_bytes=0
  local memory_level=""
  memory_level=$(
    _sys_run_native_probe 3 65536 sysctl -n kern.memorystatus_level \
      2>/dev/null
  ) || memory_level=""
  if _sys_normalize_uint "$memory_level" 100 \
    && (( total_bytes <= _SYS_MAX_INTEGER / 100 )); then
    memory_level="$REPLY"
    available_bytes=$(( total_bytes * memory_level / 100 ))
  else
    vm_output=$(
      _sys_run_native_probe 3 1048576 vm_stat 2>/dev/null
    ) || return 1
    page_size=$(print -r -- "$vm_output" | command awk '
      NR == 1 && match($0, /page size of [0-9]+ bytes/) {
        value = substr($0, RSTART, RLENGTH)
        gsub(/[^0-9]/, "", value)
        print value
        exit
      }
    ')
    available_pages=$(print -r -- "$vm_output" | LC_ALL=C command awk -F: '
      $1 == "Pages free" || $1 == "Pages inactive" || $1 == "Pages speculative" {
        if (seen[$1]++ || NF != 2 || $2 !~ /^[[:space:]]*[0-9]+[.]?[[:space:]]*$/) {
          invalid = 1
          next
        }
        value = $2
        sub(/[.][[:space:]]*$/, "", value)
        pages += value + 0
        count++
      }
      END {
        if (invalid || count != 3) exit 1
        printf "%.0f\n", pages
      }
    ') || return 1
    _sys_normalize_uint "$page_size" || return 1
    page_size="$REPLY"
    _sys_normalize_uint "$available_pages" || return 1
    available_pages="$REPLY"
    (( page_size > 0 \
      && available_pages <= _SYS_MAX_INTEGER / page_size )) || return 1
    available_bytes=$(( page_size * available_pages ))
  fi
  (( available_bytes <= total_bytes )) || return 1
  # A failed optional swap read must not erase known memory fields or
  # collapse numeric TSV positions into the fields that follow them.
  swap_total_bytes=unknown
  swap_free_bytes=unknown
  # sysctl prints decimals with the radix of its locale, so the probe runs in
  # the C locale that the parser reads.
  swap_output=$(
    LC_ALL=C _sys_run_native_probe 3 65536 sysctl -n vm.swapusage 2>/dev/null
  ) || swap_output=""
  if [[ -n "$swap_output" ]]; then
    swap_record=$(print -r -- "$swap_output" | LC_ALL=C command awk '
      function to_bytes(value, suffix, number) {
        if (value !~ /^[0-9]+([.][0-9]+)?[KMGT]?$/) return -1
        suffix = substr(value, length(value), 1)
        if (suffix ~ /^[KMGT]$/) number = substr(value, 1, length(value) - 1) + 0
        else return value + 0
        if (suffix == "T") return number * 1099511627776
        if (suffix == "G") return number * 1073741824
        if (suffix == "M") return number * 1048576
        return number * 1024
      }
      {
        for (i = 1; i + 2 <= NF; i++) {
          if ($i == "total" && $(i + 1) == "=") { total = $(i + 2); totals++ }
          if ($i == "free" && $(i + 1) == "=") { free = $(i + 2); frees++ }
        }
      }
      END {
        if (totals != 1 || frees != 1) exit 1
        total = to_bytes(total)
        free = to_bytes(free)
        if (total < 0 || free < 0) exit 1
        printf "%.0f\t%.0f\n", total, free
      }
    ') || swap_record=""
    local parsed_swap_total parsed_swap_free
    IFS=$'\t' read -r parsed_swap_total parsed_swap_free <<< "$swap_record"
    if _sys_normalize_uint "$parsed_swap_total"; then
      parsed_swap_total="$REPLY"
      if _sys_normalize_uint "$parsed_swap_free" \
        && (( REPLY <= parsed_swap_total )); then
        swap_total_bytes="$parsed_swap_total"
        swap_free_bytes="$REPLY"
      fi
    fi
  fi

  printf '%s\t%s\t%s\t%s\n' \
    "$total_bytes" "$available_bytes" \
    "$swap_total_bytes" "$swap_free_bytes"
}

# stdout TSV: positive logical-core-count or "unknown", CPU model.
_sys_macos_diag_cpu_record() {
  local core_count model_name
  core_count=$(
    _sys_run_native_probe 3 65536 sysctl -n hw.logicalcpu 2>/dev/null
  ) || core_count=unknown
  local REPLY
  if _sys_normalize_uint "$core_count" 1048576 && (( REPLY > 0 )); then
    core_count="$REPLY"
  else
    core_count=unknown
  fi
  model_name=$(
    _sys_run_native_probe 3 65536 \
      sysctl -n machdep.cpu.brand_string 2>/dev/null
  ) \
    || model_name=""
  if [[ -z "$model_name" ]]; then
    model_name=$(
      _sys_run_native_probe 3 65536 sysctl -n hw.model 2>/dev/null
    ) || model_name="Unknown"
  fi
  model_name="${model_name//$'\t'/ }"
  model_name="${model_name//$'\n'/ }"
  printf '%s\t%s\n' "$core_count" "$model_name"
}

# stdout TSV: uptime-seconds, 1-minute, 5-minute, and 15-minute load.
_sys_macos_diag_runtime_record() {
  emulate -L zsh
  local MATCH MBEGIN MEND
  local -a match=() mbegin=() mend=()
  local boot_record boot_seconds now_seconds uptime_seconds load_record
  boot_record=$(
    _sys_run_native_probe 3 65536 sysctl -n kern.boottime 2>/dev/null
  ) || return 1
  boot_seconds=$(print -r -- "$boot_record" | command awk '
    {
      for (i = 1; i <= NF; i++) {
        if ($i == "sec") {
          value = $(i + 2)
          gsub(/[^0-9]/, "", value)
          print value
          exit
        }
      }
    }
  ')
  now_seconds=$(
    _sys_run_native_probe 3 65536 date +%s 2>/dev/null
  ) || return 1
  local REPLY
  _sys_normalize_uint "$boot_seconds" || return 1
  boot_seconds="$REPLY"
  _sys_normalize_uint "$now_seconds" || return 1
  now_seconds="$REPLY"
  (( now_seconds >= boot_seconds )) || return 1
  uptime_seconds=$(( now_seconds - boot_seconds ))

  # The load averages are decimals; see the swap probe for the locale.
  load_record=$(
    LC_ALL=C _sys_run_native_probe 3 65536 sysctl -n vm.loadavg 2>/dev/null
  ) || return 1
  load_record="${load_record//[\{\}]/}"
  local -a load_parts=( ${(z)load_record} )
  (( ${#load_parts} >= 3 )) || return 1
  local load_value
  for load_value in "${(@)load_parts[1,3]}"; do
    [[ ${#load_value} -le 32 \
      && "$load_value" =~ '^[0-9]+([.][0-9]+)?$' ]] || return 1
  done
  printf '%s\t%s\t%s\t%s\n' \
    "$uptime_seconds" "${load_parts[1]}" \
    "${load_parts[2]}" "${load_parts[3]}"
}

# stdout TSV records: display label, installed package count. A cask count
# whose listing failed is "unknown", never a zero.
_sys_macos_diag_package_records() {
  local package_manager="$1"
  local package_output=""
  local -a package_lines=()

  case "$package_manager" in
    brew)
      local formula_output cask_output cask_count=unknown
      local -a formula_lines=() cask_lines=()
      formula_output=$(
        HOMEBREW_CURL_RETRIES=0 HOMEBREW_NO_ANALYTICS=1 \
          HOMEBREW_NO_ENV_HINTS=1 HOMEBREW_NO_AUTO_UPDATE=1 \
          _sys_run_native_probe 5 1048576 \
          brew list --formula 2>/dev/null
      ) \
        || return 1
      if cask_output=$(
        HOMEBREW_CURL_RETRIES=0 HOMEBREW_NO_ANALYTICS=1 \
          HOMEBREW_NO_ENV_HINTS=1 HOMEBREW_NO_AUTO_UPDATE=1 \
          _sys_run_native_probe 5 1048576 \
          brew list --cask 2>/dev/null
      ); then
        [[ -n "$cask_output" ]] && cask_lines=("${(@f)cask_output}")
        cask_count="${#cask_lines}"
      fi
      [[ -n "$formula_output" ]] && formula_lines=("${(@f)formula_output}")
      printf 'Brew formulae\t%d\n' "${#formula_lines}"
      printf 'Brew casks\t%s\n' "$cask_count"
      ;;
    softwareupdate)
      command -v pkgutil &>/dev/null || return 3
      package_output=$(
        _sys_run_native_probe 5 1048576 pkgutil --pkgs 2>/dev/null
      ) \
        || return 1
      [[ -n "$package_output" ]] && package_lines=("${(@f)package_output}")
      printf 'Installer packages\t%d\n' "${#package_lines}"
      ;;
    unavailable)
      return 3
      ;;
    *)
      return 2
      ;;
  esac
}

# stdout TSV records: zombie PID, command name.
_sys_macos_diag_zombie_records() {
  setopt LOCAL_OPTIONS PIPE_FAIL
  _sys_run_native_probe 5 1048576 \
    ps -ww -axo pid=,state=,comm= 2>/dev/null | command awk '
    $2 ~ /^Z/ {
      pid = $1
      $1 = ""
      $2 = ""
      sub(/^[[:space:]]+/, "", $0)
      gsub(/\t/, " ", $0)
      printf "%s\t%s\n", pid, $0
    }
  '
}

# stdout TSV records: launchd label, detail. failed selects jobs that are not
# running and last exited with a positive status; a running job's status
# describes an earlier run. signaled selects jobs that are not running and
# last ended by a signal (a negative status), which is advisory. Apple's own
# com.apple.* jobs are skipped unless SYS_HEALTH_INCLUDE_APPLE_JOBS=1.
# Usage: _sys_macos_diag_launchd_records <failed|signaled>
_sys_macos_diag_launchd_records() {
  setopt LOCAL_OPTIONS PIPE_FAIL
  local record_kind="${1:-}" include_apple=0
  [[ "$record_kind" == failed || "$record_kind" == signaled ]] || return 2
  [[ "${SYS_HEALTH_INCLUDE_APPLE_JOBS:-0}" == 1 ]] && include_apple=1
  _sys_run_native_probe 5 1048576 \
    launchctl list 2>/dev/null | command awk \
      -v kind="$record_kind" -v include_apple="$include_apple" '
    BEGIN { FS = "[ \t]+" }
    $1 == "-" && NF >= 3 {
      label = $0
      sub(/^[^ \t]+[ \t]+[^ \t]+[ \t]+/, "", label)
      gsub(/\t/, " ", label)
      if (label == "" || (!include_apple && label ~ /^com\.apple\./)) next
      if (kind == "failed" && $2 ~ /^[1-9][0-9]*$/) {
        printf "%s\tlast-exit=%s\n", label, $2
      } else if (kind == "signaled" && $2 ~ /^-[1-9][0-9]*$/) {
        printf "%s\tsignal=%s\n", label, substr($2, 2)
      }
    }
  '
}

# stdout TSV records: failed launchd label, last exit status.
_sys_macos_diag_failed_service_records() {
  _sys_macos_diag_launchd_records failed
}

# stdout TSV records: launchd label, signal number; advisory only.
_sys_macos_diag_signaled_service_records() {
  _sys_macos_diag_launchd_records signaled
}

# macOS has no kernel OOM log: memory pressure ends processes through jetsam,
# which this read-only check cannot attribute. Status 3: not applicable.
_sys_macos_diag_oom_event_count() {
  return 3
}

# REPLY: where macOS mounts the Data volume.
_sys_macos_data_volume_path() {
  REPLY=/System/Volumes/Data
}

# REPLY: the directory holding Apple's Command Line Tools placeholders.
_sys_macos_clt_stub_dir() {
  REPLY=/usr/bin
}

# stdout: the volume whose usage describes this Mac. Since macOS 10.15 the
# root file system is a sealed, read-only system snapshot; user data, apps,
# and caches live on the Data volume mounted at /System/Volumes/Data.
_sys_macos_diag_root_volume() {
  local REPLY
  _sys_macos_data_volume_path
  if [[ "$REPLY" == /* && -d "$REPLY" && ! -L "$REPLY" ]]; then
    print -r -- "$REPLY"
  else
    print -r -- "/"
  fi
}

# True when <path>, the program of <tool>, is an Apple Command Line Tools
# placeholder or a link to one, such as a pip that links to pip3: the
# /usr/bin/git, /usr/bin/python3, or /usr/bin/pip3 shim while xcode-select
# reports no installed developer directory. Running a placeholder opens an
# installation dialog, so callers treat the tool as absent instead.
# Usage: _sys_macos_clt_placeholder <tool> <path>
_sys_macos_clt_placeholder() {
  local tool_name="${1:-}" program="${2:-}" developer_dir="" REPLY
  # The probe below resolves xcode-select through this function.
  [[ "$tool_name" != xcode-select ]] || return 1
  _sys_macos_clt_stub_dir
  [[ "$program" == "$REPLY"/(git|python3|pip3) \
    || "${program:P}" == "$REPLY"/(git|python3|pip3) ]] || return 1
  developer_dir=$(
    _sys_run_native_probe 3 4096 xcode-select -p </dev/null 2>/dev/null
  ) || return 0
  developer_dir="${developer_dir%%$'\n'*}"
  [[ -n "$developer_dir" && -d "$developer_dir" ]] && return 1
  return 0
}

# stdout TSV records: label, kind, title. kind is install for an update that
# installs without a restart, restart for one that needs a restart or
# shutdown, and os for a macOS update or upgrade, which also needs volume-owner
# credentials on Apple silicon. Parses `softwareupdate --list` in the current
# "* Label:" layout and the older "   * <label>" layout. Status 0: parsed, and
# no record means that softwareupdate reported no new software; 1: the list
# failed, or its output was unrecognized or held an unsafe label; 124: timeout.
# Usage: _sys_macos_softwareupdate_records <softwareupdate-program>
_sys_macos_softwareupdate_records() {
  local program="${1:-}" list_output=""
  local -i list_rc=0
  list_output=$(
    LC_ALL=C _sys_run_bounded_probe --merge-stderr 120 262144 \
      "$program" --list </dev/null
  ) || list_rc=$?
  (( list_rc == 0 )) || return $list_rc
  _sys_macos_softwareupdate_parse "$list_output"
}

# Pure parser behind _sys_macos_softwareupdate_records.
# Usage: _sys_macos_softwareupdate_parse <softwareupdate-list-output>
_sys_macos_softwareupdate_parse() {
  emulate -L zsh
  local MATCH MBEGIN MEND
  local list_output="${1:-}" line="" label="" detail=""
  local -a match=() mbegin=() mend=() labels=() details=()
  local -i no_updates=0 index=0
  for line in "${(@f)list_output}"; do
    line="${line//$'\r'/}"
    if [[ "$line" == *"No new software available"* ]]; then
      no_updates=1
    elif [[ "$line" =~ '^\* Label: (.*)$' \
      || "$line" =~ '^[[:space:]]+\* (.*)$' ]]; then
      labels+=("${match[1]}")
      details+=("")
    elif [[ "$line" =~ '^[[:space:]]+([^[:space:]].*)$' ]] \
      && (( ${#labels} > 0 )) && [[ -z "${details[-1]}" ]]; then
      details[-1]="${match[1]}"
    fi
  done
  if (( ${#labels} == 0 )); then
    (( no_updates )) && return 0
    return 1
  fi

  local kind="" title=""
  local -A seen=()
  for (( index = 1; index <= ${#labels}; index++ )); do
    label="${labels[index]}"
    detail="${details[index]}"
    [[ -n "$label" && ${#label} -le 255 \
      && "$label" != [-[:space:]]* && "$label" != *[[:space:]] \
      && "$label" != *[[:cntrl:]]* ]] || return 1
    (( ${+seen[$label]} )) && continue
    seen[$label]=1
    detail="${detail//[[:cntrl:]]/ }"
    title=""
    if [[ "$detail" =~ '^Title: (.*), Version: ' ]]; then
      title="${match[1]}"
    elif [[ "$detail" =~ '^([^(,]*[^(, ])[[:space:]]*\(' ]]; then
      title="${match[1]}"
    fi
    [[ -n "$title" ]] || title="$label"
    title="${title[1,255]}"
    if [[ "$title" == macOS || "$title" == "macOS "* \
      || "$label" == macOS* ]]; then
      kind=os
    elif [[ "$detail" =~ 'Action: [[:alpha:]]' \
      || "$detail" == *"[restart]"* || "$detail" == *"[shut down]"* ]]; then
      kind=restart
    else
      kind=install
    fi
    printf '%s\t%s\t%s\n' "$label" "$kind" "$title"
  done
  return 0
}

_sys_macos_diag_journal_size() {
  return 3
}

_sys_macos_diag_pending_reboot() {
  return 1
}

typeset -g _SYS_MACOS_ADAPTER_SOURCED=1
typeset -g +x _SYS_MACOS_ADAPTER_SOURCED
