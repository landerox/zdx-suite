#!/usr/bin/env zsh
# =============================================================================
# System Linux Adapter: capability probes and typed diagnostic collectors
# =============================================================================
#
# Loaded by sys-menu.zsh after sys-common.zsh and sys-capabilities.zsh.
# Safe to re-source; defines private read-only probes and typed collectors.
#

if [[ "${_SYS_LINUX_ADAPTER_SOURCED:-}" == 1 ]] \
  && (( ${+functions[_sys_linux_package_manager]} )); then
  typeset -g +x _SYS_LINUX_ADAPTER_SOURCED
  return 0 2>/dev/null || exit 0
fi
unset _SYS_LINUX_ADAPTER_SOURCED

_sys_linux_package_manager() {
  if command -v apt-get &>/dev/null; then
    print -r -- "apt"
  elif command -v dnf &>/dev/null; then
    print -r -- "dnf"
  elif command -v pacman &>/dev/null; then
    print -r -- "pacman"
  elif command -v zypper &>/dev/null; then
    print -r -- "zypper"
  elif command -v apk &>/dev/null; then
    print -r -- "apk"
  elif command -v brew &>/dev/null; then
    print -r -- "brew"
  else
    print -r -- "unavailable"
  fi
}

_sys_linux_service_manager() {
  if [[ -d /run/systemd/system ]] && command -v systemctl &>/dev/null; then
    print -r -- "systemd"
  else
    print -r -- "unavailable"
  fi
}

_sys_linux_process_backend() {
  local REPLY="" process_program=""
  _sys_bootstrap_program ps || {
    print -r -- "unavailable"
    return 0
  }
  process_program="$REPLY"
  if LC_ALL=C _sys_run_with_timeout 3 \
      "$process_program" -eo pid=,uid=,pcpu=,pmem=,comm= \
      --sort=-pcpu </dev/null >/dev/null 2>&1 \
    && LC_ALL=C _sys_run_with_timeout 3 \
      "$process_program" -p "$$" -o uid= -o lstart= -o comm= \
      </dev/null >/dev/null 2>&1; then
    print -r -- "procps"
  else
    print -r -- "unavailable"
  fi
}

# Prefer ss: it lists sockets whose owner is not visible to this user, which
# lets port targets fail closed. A non-root lsof omits those sockets.
_sys_linux_ports_backend() {
  local REPLY
  if _sys_bootstrap_program ss; then
    print -r -- "ss"
  elif _sys_bootstrap_program lsof; then
    print -r -- "lsof"
  else
    print -r -- "unavailable"
  fi
}

_sys_linux_snapd_available() {
  command -v snap &>/dev/null && [[ -S /run/snapd.socket ]]
}

# stdout: one human-readable operating-system name.
_sys_linux_diag_os_name() {
  local release_name=""

  if [[ -r /etc/os-release ]]; then
    release_name=$(command awk -F= '
      $1 == "PRETTY_NAME" {
        value = substr($0, index($0, "=") + 1)
        sub(/^"/, "", value)
        sub(/"$/, "", value)
        print value
        exit
      }
    ' /etc/os-release 2>/dev/null)
  fi

  if [[ -z "$release_name" ]] && command -v lsb_release &>/dev/null; then
    release_name=$(
      _sys_run_native_probe 3 65536 lsb_release -ds 2>/dev/null
    )
  fi

  print -r -- "${release_name:-Linux}"
}

# stdout TSV: total-bytes, available-bytes, swap-total-bytes, swap-free-bytes.
# A swap field that the kernel does not report is "unknown". MemAvailable can
# be a true zero, so only its absence, before Linux 3.14, selects the estimate.
_sys_linux_diag_memory_record() {
  [[ -r /proc/meminfo ]] || return 1

  LC_ALL=C command awk '
    BEGIN { swap_total = swap_free = "unknown" }
    $1 == "MemTotal:" { total = $2 * 1024 }
    $1 == "MemAvailable:" { available = $2 * 1024; has_available = 1 }
    $1 == "MemFree:" { free = $2 * 1024 }
    $1 == "Buffers:" { buffers = $2 * 1024 }
    $1 == "Cached:" { cached = $2 * 1024 }
    $1 == "SReclaimable:" { reclaimable = $2 * 1024 }
    $1 == "Shmem:" { shmem = $2 * 1024 }
    $1 == "SwapTotal:" { swap_total = sprintf("%.0f", $2 * 1024) }
    $1 == "SwapFree:" { swap_free = sprintf("%.0f", $2 * 1024) }
    END {
      if (total <= 0) exit 1
      if (!has_available) {
        available = free + buffers + cached + reclaimable - shmem
      }
      if (available < 0) available = 0
      printf "%.0f\t%.0f\t%s\t%s\n", \
        total, available, swap_total, swap_free
    }
  ' /proc/meminfo 2>/dev/null
}

# stdout TSV: positive logical-core-count or "unknown", CPU model.
_sys_linux_diag_cpu_record() {
  emulate -L zsh
  local MATCH MBEGIN MEND
  local -a match=() mbegin=() mend=()
  local core_count="" model_name="" REPLY

  if command -v getconf &>/dev/null; then
    core_count=$(
      _sys_run_native_probe 3 65536 getconf _NPROCESSORS_ONLN 2>/dev/null
    ) || core_count=""
  fi
  if { ! _sys_normalize_uint "$core_count" 1048576 || (( REPLY == 0 )); } \
    && command -v nproc &>/dev/null; then
    core_count=$(_sys_run_native_probe 3 65536 nproc 2>/dev/null) || core_count=""
  fi
  if { ! _sys_normalize_uint "$core_count" 1048576 || (( REPLY == 0 )); } \
    && [[ -r /proc/cpuinfo ]]; then
    core_count=$(command awk -F: '$1 ~ /^processor[[:space:]]*$/ { count++ }
      END { print count + 0 }' /proc/cpuinfo 2>/dev/null) || core_count=""
  fi

  if [[ -r /proc/cpuinfo ]]; then
    model_name=$(command awk -F: '
      $1 ~ /^(model name|Hardware|Processor)[[:space:]]*$/ {
        value = $2
        sub(/^[[:space:]]+/, "", value)
        print value
        exit
      }
    ' /proc/cpuinfo 2>/dev/null)
  fi

  if _sys_normalize_uint "$core_count" 1048576 && (( REPLY > 0 )); then
    core_count="$REPLY"
  else
    core_count=unknown
  fi
  model_name="${model_name//$'\t'/ }"
  model_name="${model_name//$'\n'/ }"
  printf '%s\t%s\n' "$core_count" "${model_name:-Unknown}"
}

# stdout TSV: uptime-seconds, 1-minute, 5-minute, and 15-minute load.
_sys_linux_diag_runtime_record() {
  emulate -L zsh
  local MATCH MBEGIN MEND
  local -a match=() mbegin=() mend=()
  [[ -r /proc/uptime && -r /proc/loadavg ]] || return 1

  local uptime_seconds ignored load_one load_five load_fifteen
  IFS=' ' read -r uptime_seconds ignored < /proc/uptime || return 1
  IFS=' ' read -r load_one load_five load_fifteen ignored < /proc/loadavg || return 1
  uptime_seconds="${uptime_seconds%%.*}"
  [[ "$uptime_seconds" =~ '^[0-9]+$' ]] || return 1

  printf '%s\t%s\t%s\t%s\n' \
    "$uptime_seconds" "$load_one" "$load_five" "$load_fifteen"
}

# stdout TSV records: display label, installed package count. A Homebrew cask
# or Snap count whose listing failed is "unknown", never a zero.
_sys_linux_diag_package_records() {
  local package_manager="$1"
  local package_output=""
  local -a package_lines=()

  case "$package_manager" in
    apt)
      package_output=$(
        _sys_run_native_probe 5 1048576 \
          dpkg-query -W '-f=${db:Status-Status}\n' 2>/dev/null
      ) || return 1
      [[ -n "$package_output" ]] && package_lines=("${(@f)package_output}")
      local package_state
      local -i installed_count=0
      for package_state in "${package_lines[@]}"; do
        case "$package_state" in
          installed) (( ++installed_count )) ;;
          not-installed|config-files|half-installed|unpacked|half-configured|triggers-awaited|triggers-pending) ;;
          *) return 1 ;;
        esac
      done
      printf 'APT packages\t%d\n' "$installed_count"
      ;;
    dnf|zypper)
      package_output=$(
        _sys_run_native_probe 5 1048576 rpm -qa 2>/dev/null
      ) || return 1
      [[ -n "$package_output" ]] && package_lines=("${(@f)package_output}")
      printf 'RPM packages\t%d\n' "${#package_lines}"
      ;;
    pacman)
      package_output=$(
        _sys_run_native_probe 5 1048576 pacman -Qq 2>/dev/null
      ) || return 1
      [[ -n "$package_output" ]] && package_lines=("${(@f)package_output}")
      printf 'Pacman packages\t%d\n' "${#package_lines}"
      ;;
    apk)
      package_output=$(
        _sys_run_native_probe 5 1048576 apk info 2>/dev/null
      ) || return 1
      [[ -n "$package_output" ]] && package_lines=("${(@f)package_output}")
      printf 'APK packages\t%d\n' "${#package_lines}"
      ;;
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
    unavailable)
      return 3
      ;;
    *)
      return 2
      ;;
  esac

  if _sys_linux_snapd_available && _sys_tool_available snap; then
    local snap_output
    local -a snap_lines=()
    snap_output=$(
      _sys_run_native_probe 3 1048576 snap list 2>/dev/null
    ) || {
      printf 'Snap packages\tunknown\n'
      return 0
    }
    [[ -n "$snap_output" ]] && snap_lines=("${(@f)snap_output}")
    (( ${#snap_lines} > 0 )) && snap_lines=("${snap_lines[@]:1}")
    printf 'Snap packages\t%d\n' "${#snap_lines}"
  fi
}

# stdout TSV records: zombie PID, command name.
_sys_linux_diag_zombie_records() {
  setopt LOCAL_OPTIONS PIPE_FAIL
  _sys_run_native_probe 5 1048576 \
    ps -eo pid=,stat=,comm= 2>/dev/null | command awk '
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

# stdout TSV records: failed systemd unit, state and description.
_sys_linux_diag_failed_service_records() {
  setopt LOCAL_OPTIONS PIPE_FAIL
  _sys_run_native_probe 5 1048576 \
    systemctl --failed --no-legend --no-pager --plain 2>/dev/null \
    | command awk '
      NF >= 4 {
        unit = $1
        detail = $3 "/" $4
        for (i = 5; i <= NF; i++) detail = detail " " $i
        gsub(/\t/, " ", detail)
        printf "%s\t%s\n", unit, detail
      }
    '
}

# stdout: decimal count. A kernel log that cannot be read returns the status
# of dmesg; status 3 is reserved for platforms without a kernel OOM log.
_sys_linux_diag_oom_event_count() {
  setopt LOCAL_OPTIONS PIPE_FAIL
  local kernel_log
  kernel_log=$(_sys_run_native_probe 5 1048576 dmesg 2>/dev/null) || return $?
  print -r -- "$kernel_log" | command awk '
    BEGIN { count = 0 }
    tolower($0) ~ /out of memory: killed process [1-9][0-9]*([[:space:]]|$)/ { count++ }
    END { print count }
  '
}

# stdout: journal disk-usage value as reported by journalctl.
_sys_linux_diag_journal_size() {
  setopt LOCAL_OPTIONS PIPE_FAIL
  _sys_run_native_probe 5 65536 \
    journalctl --disk-usage 2>/dev/null | command awk '
    {
      for (i = 1; i <= NF; i++) {
        if ($i ~ /^[0-9]+([.][0-9]+)?([KMGTPE](i?B)?|B)\.?$/) {
          gsub(/\.$/, "", $i)
          print $i
          exit
        }
      }
    }
  '
}

# stdout: optional package reason. Status 1 means no reboot is pending.
_sys_linux_diag_pending_reboot() {
  [[ -f /var/run/reboot-required ]] || return 1

  if [[ -r /var/run/reboot-required.pkgs ]]; then
    command awk 'NF { printf "%s%s", separator, $0; separator = " " }
      END { if (separator != "") print "" }' \
      /var/run/reboot-required.pkgs 2>/dev/null
  fi
  return 0
}

typeset -g _SYS_LINUX_ADAPTER_SOURCED=1
typeset -g +x _SYS_LINUX_ADAPTER_SOURCED
