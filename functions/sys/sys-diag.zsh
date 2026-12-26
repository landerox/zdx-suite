#!/usr/bin/env zsh
# =============================================================================
# System Diagnostics: portable read-only host information and health
# =============================================================================
#
# Loaded by sys-menu.zsh after sys-common.zsh, sys-capabilities.zsh, and the
# platform adapters.
# Safe to re-source; defines functions and read-only constants only.
#

if [[ "${_SYS_DIAG_SOURCED:-}" == 1 ]] \
  && (( ${+functions[_sys_diag_os_name]} )); then
  typeset -g +x _SYS_DIAG_SOURCED
  return 0 2>/dev/null || exit 0
fi
unset _SYS_DIAG_SOURCED

# --- Platform data routing --------------------------------------------------

_sys_diag_os_name() {
  local os_name environment_name
  os_name=$(_sys_capability_value os) || return 1
  environment_name=$(_sys_capability_value environment) || return 1

  case "$os_name:$environment_name" in
    linux:wsl)    _sys_wsl_diag_os_name ;;
    linux:native) _sys_linux_diag_os_name ;;
    darwin:*)     _sys_macos_diag_os_name ;;
    *)            print -r -- "Unknown" ;;
  esac
}

_sys_diag_memory_record() {
  local os_name environment_name
  os_name=$(_sys_capability_value os) || return 1
  environment_name=$(_sys_capability_value environment) || return 1

  case "$os_name:$environment_name" in
    linux:wsl)    _sys_wsl_diag_memory_record ;;
    linux:native) _sys_linux_diag_memory_record ;;
    darwin:*)     _sys_macos_diag_memory_record ;;
    *)            return 3 ;;
  esac
}

_sys_diag_cpu_record() {
  local os_name environment_name
  os_name=$(_sys_capability_value os) || return 1
  environment_name=$(_sys_capability_value environment) || return 1

  case "$os_name:$environment_name" in
    linux:wsl)    _sys_wsl_diag_cpu_record ;;
    linux:native) _sys_linux_diag_cpu_record ;;
    darwin:*)     _sys_macos_diag_cpu_record ;;
    *)            return 3 ;;
  esac
}

_sys_diag_runtime_record() {
  local os_name environment_name
  os_name=$(_sys_capability_value os) || return 1
  environment_name=$(_sys_capability_value environment) || return 1

  case "$os_name:$environment_name" in
    linux:wsl)    _sys_wsl_diag_runtime_record ;;
    linux:native) _sys_linux_diag_runtime_record ;;
    darwin:*)     _sys_macos_diag_runtime_record ;;
    *)            return 3 ;;
  esac
}

_sys_diag_package_records() {
  local os_name environment_name package_manager
  os_name=$(_sys_capability_value os) || return 1
  environment_name=$(_sys_capability_value environment) || return 1
  package_manager=$(_sys_capability_value package_manager) || return 1

  case "$os_name:$environment_name" in
    linux:wsl)    _sys_wsl_diag_package_records "$package_manager" ;;
    linux:native) _sys_linux_diag_package_records "$package_manager" ;;
    darwin:*)     _sys_macos_diag_package_records "$package_manager" ;;
    *)            return 3 ;;
  esac
}

_sys_diag_zombie_records() {
  local process_backend
  process_backend=$(_sys_capability_value process_backend) || return 1

  case "$process_backend" in
    procps) _sys_linux_diag_zombie_records ;;
    bsd-ps) _sys_macos_diag_zombie_records ;;
    *)      return 3 ;;
  esac
}

_sys_diag_failed_service_records() {
  local service_manager environment_name
  service_manager=$(_sys_capability_value service_manager) || return 1
  environment_name=$(_sys_capability_value environment) || return 1

  case "$service_manager:$environment_name" in
    systemd:wsl)    _sys_wsl_diag_failed_service_records ;;
    systemd:native) _sys_linux_diag_failed_service_records ;;
    launchd:*)      _sys_macos_diag_failed_service_records ;;
    *)              return 3 ;;
  esac
}

# stdout TSV records: service, signal detail, for jobs that last ended by a
# signal. Advisory; status 3 where the service manager reports no such state.
_sys_diag_signaled_service_records() {
  local service_manager
  service_manager=$(_sys_capability_value service_manager) || return 1

  case "$service_manager" in
    launchd) _sys_macos_diag_signaled_service_records ;;
    *)       return 3 ;;
  esac
}

# stdout: the path whose file system describes the host's main disk: the Data
# volume on macOS, whose root is a sealed system snapshot, and / elsewhere.
_sys_diag_root_volume() {
  local os_name
  os_name=$(_sys_capability_value os) || os_name="unknown"

  case "$os_name" in
    darwin) _sys_macos_diag_root_volume ;;
    *)      print -r -- "/" ;;
  esac
}

_sys_diag_oom_event_count() {
  local os_name environment_name
  os_name=$(_sys_capability_value os) || return 1
  environment_name=$(_sys_capability_value environment) || return 1

  case "$os_name:$environment_name" in
    linux:wsl)    _sys_wsl_diag_oom_event_count ;;
    linux:native) _sys_linux_diag_oom_event_count ;;
    darwin:*)     _sys_macos_diag_oom_event_count ;;
    *)            return 3 ;;
  esac
}

_sys_diag_journal_size() {
  local service_manager environment_name
  service_manager=$(_sys_capability_value service_manager) || return 1
  environment_name=$(_sys_capability_value environment) || return 1

  case "$service_manager:$environment_name" in
    systemd:wsl)    _sys_wsl_diag_journal_size ;;
    systemd:native) _sys_linux_diag_journal_size ;;
    launchd:*)      _sys_macos_diag_journal_size ;;
    *)              return 3 ;;
  esac
}

_sys_diag_pending_reboot() {
  local os_name environment_name
  os_name=$(_sys_capability_value os) || return 1
  environment_name=$(_sys_capability_value environment) || return 1

  case "$os_name:$environment_name" in
    linux:wsl)    _sys_wsl_diag_pending_reboot ;;
    linux:native) _sys_linux_diag_pending_reboot ;;
    darwin:*)     _sys_macos_diag_pending_reboot ;;
    *)            return 3 ;;
  esac
}

# --- Portable collectors and formatters ------------------------------------

_sys_define_constant scalar _SYS_DIAG_MAX_KIB_FOR_BYTES 9007199254740991 || return 1
_sys_define_constant scalar _SYS_DIAG_PROBE_MAX_BYTES 1048576 || return 1

_sys_diag_usage_percent() {
  local total_value="${1:-}"
  local free_value="${2:-}"
  local REPLY
  _sys_normalize_uint "$total_value" || return 2
  total_value="$REPLY"
  _sys_normalize_uint "$free_value" || return 2
  free_value="$REPLY"
  (( total_value > 0 && free_value <= total_value )) || return 2

  local -F used_percent
  used_percent=$(( (total_value - free_value) * 100.0 / total_value ))
  printf '%.0f\n' "$used_percent"
}

# Parse one successful C-locale df observation. The complete numeric run must
# have one interpretation; raw spans preserve filesystem/mount internal spaces.
# stdout TSV: filesystem followed by the selected layout's numeric columns.
_sys_diag_df_fields() {
  emulate -L zsh
  local -x LC_ALL=C
  local kind="$1" observation="$2"
  print -r -- "$observation" | command awk -v kind="$kind" '
    function trim(value) {
      sub(/^[ \t]+/, "", value); sub(/[ \t]+$/, "", value); return value
    }
    function uint(value) { return value ~ /^[0-9]+$/ }
    function percent(value) { return value ~ /^[0-9]+%$/ }
    NR == 1 {
      header = trim($0); gsub(/[ \t]+/, " ", header)
      if (kind == "blocks" && header ~ /^Filesystem (1024-blocks|1K-blocks) Used Available (Capacity|Use%) Mounted on$/)
        width = 4
      else if (kind == "inodes" && header == "Filesystem Inodes IUsed IFree IUse% Mounted on")
        width = 4
      else if (kind == "inodes" && header ~ /^Filesystem (1024-blocks|1K-blocks) Used Available (Capacity|Use%) iused ifree %iused Mounted on$/)
        width = 7
      else bad = 1
      next
    }
    $0 !~ /^[ \t]*$/ { rows++; row = $0 }
    END {
      if (bad || rows != 1 || !width) exit 1
      rest = row; offset = 0; count = 0
      while (match(rest, /[^ \t]+/)) {
        token[++count] = substr(rest, RSTART, RLENGTH)
        start[count] = offset + RSTART
        finish[count] = start[count] + RLENGTH - 1
        offset = finish[count]; rest = substr(row, offset + 1)
      }
      matches = 0
      for (i = 2; i + width <= count; i++) {
        if (!uint(token[i]) || !uint(token[i+1]) || !uint(token[i+2]) || !percent(token[i+3])) continue
        if (width == 7 && (!uint(token[i+4]) || !uint(token[i+5]) || !percent(token[i+6]))) continue
        if (token[i+width] !~ /^\//) continue
        filesystem = trim(substr(row, 1, start[i]-1))
        mount = trim(substr(row, finish[i+width-1]+1))
        if (filesystem == "" || mount !~ /^\// || filesystem ~ /[[:cntrl:]]/ || mount ~ /[[:cntrl:]]/) continue
        if (++matches > 1) exit 1
        result = filesystem
        for (j = i; j < i + width; j++) {
          value = token[j]; sub(/%$/, "", value)
          result = result "\t" value
        }
      }
      if (matches != 1) exit 1
      printf "%s\n", result
    }
  '
}

# stdout TSV: filesystem, total-KiB, used-KiB, available-KiB, used-percent.
_sys_diag_disk_record() {
  emulate -L zsh
  local -x LC_ALL=C
  local target_path="$1" disk_output record REPLY
  local -a fields=()
  disk_output=$(
    _sys_run_native_probe 5 65536 df -Pk "$target_path" 2>/dev/null
  ) || return $?
  record=$(_sys_diag_df_fields blocks "$disk_output") || return 1
  IFS=$'\t' read -rA fields <<< "$record"
  (( ${#fields} == 5 )) || return 1
  local -i index
  for index in 2 3 4; do
    _sys_normalize_uint "${fields[index]}" "$_SYS_DIAG_MAX_KIB_FOR_BYTES" || return 1
    fields[index]="$REPLY"
  done
  _sys_normalize_uint "${fields[5]}" 1000 || return 1
  print -r -- "${fields[1]}"$'\t'"${fields[2]}"$'\t'"${fields[3]}"$'\t'"${fields[4]}"$'\t'"$REPLY"
}

# stdout: inode usage percentage without the percent sign.
_sys_diag_inode_percent() {
  emulate -L zsh
  local -x LC_ALL=C
  local target_path="$1" inode_output record REPLY maximum
  local -a fields=()
  inode_output=$(
    _sys_run_native_probe 5 65536 df -Pki "$target_path" 2>/dev/null
  ) || return $?
  record=$(_sys_diag_df_fields inodes "$inode_output") || return 1
  IFS=$'\t' read -rA fields <<< "$record"
  (( ${#fields} == 5 || ${#fields} == 8 )) || return 1
  local -i index
  for (( index = 2; index <= ${#fields}; index++ )); do
    maximum="$_SYS_MAX_INTEGER"
    if (( index == 5 || index == 8 )); then
      maximum=1000
    elif (( ${#fields} == 8 && index < 5 )); then
      maximum="$_SYS_DIAG_MAX_KIB_FOR_BYTES"
    fi
    _sys_normalize_uint "${fields[index]}" "$maximum" || return 1
    fields[index]="$REPLY"
  done
  print -r -- "${fields[-1]}"
}

_sys_diag_format_bytes() {
  local byte_count="${1:-0}"
  local REPLY
  # A dot for decimals, like the durations. LC_ALL also overrides a user LC_ALL.
  local LC_ALL=C
  _sys_normalize_uint "$byte_count" || {
    print -r -- "unknown"
    return 2
  }
  byte_count="$REPLY"

  if (( byte_count >= 1099511627776 )); then
    printf '%.1f TiB' $(( byte_count / 1099511627776.0 ))
  elif (( byte_count >= 1073741824 )); then
    printf '%.1f GiB' $(( byte_count / 1073741824.0 ))
  elif (( byte_count >= 1048576 )); then
    printf '%.1f MiB' $(( byte_count / 1048576.0 ))
  elif (( byte_count >= 1024 )); then
    printf '%.1f KiB' $(( byte_count / 1024.0 ))
  else
    printf '%d B' "$byte_count"
  fi
}

_sys_diag_format_uptime() {
  local uptime_seconds="${1:-0}"
  local REPLY
  _sys_normalize_uint "$uptime_seconds" || {
    print -r -- "unknown"
    return 2
  }
  uptime_seconds="$REPLY"

  _sys_duration_label "$uptime_seconds" || return $?
  print -r -- "$REPLY"
}

_sys_diag_tool_version() {
  setopt LOCAL_OPTIONS PIPE_FAIL
  local tool_name="$1"

  case "$tool_name" in
    git)       _sys_run_native_probe 3 65536 git --version 2>/dev/null | command awk '{ print $3 }' ;;
    python3)   _sys_run_native_probe 3 65536 python3 --version 2>/dev/null | command awk '{ print $2 }' ;;
    uv)        _sys_run_native_probe 3 65536 uv --version 2>/dev/null | command awk '{ print $2 }' ;;
    node)      _sys_run_native_probe 3 65536 node --version 2>/dev/null ;;
    rustc)     _sys_run_native_probe 3 65536 rustc --version 2>/dev/null | command awk '{ print $2 }' ;;
    go)        _sys_run_native_probe 3 65536 go version 2>/dev/null | command awk '{ sub(/^go/, "", $3); print $3 }' ;;
    docker)    _sys_run_native_probe 3 65536 docker --version 2>/dev/null | command awk '{ gsub(/,/, "", $3); print $3 }' ;;
    gcloud)    _sys_run_native_probe 3 65536 gcloud --version 2>/dev/null | command awk 'NR == 1 { print $NF }' ;;
    terraform) _sys_run_native_probe 3 65536 terraform --version 2>/dev/null | command awk 'NR == 1 { print $NF }' ;;
    tofu)      _sys_run_native_probe 3 65536 tofu --version 2>/dev/null | command awk 'NR == 1 { print $NF }' ;;
    kubectl)
      _sys_run_native_probe 3 65536 \
        kubectl version --client -o json 2>/dev/null \
        | command sed -n 's/.*"gitVersion":[[:space:]]*"\([^"]*\)".*/\1/p'
      ;;
    helm)      _sys_run_native_probe 3 65536 helm version --short 2>/dev/null | command sed 's/^v//' ;;
    starship)  _sys_run_native_probe 3 65536 starship --version 2>/dev/null | command awk 'NR == 1 { print $NF }' ;;
    *)         return 2 ;;
  esac
}

# Renders a tool's version only for the executable the user's PATH selects
# and the suite may run: never a Windows program reached through WSL interop,
# a world-writable file, or a macOS Command Line Tools placeholder.
_sys_diag_render_tool() {
  local display_name="$1" tool_name="$2"
  _sys_tool_available "$tool_name" || return 0

  local version_value
  version_value=$(_sys_diag_tool_version "$tool_name") || return 0
  [[ -n "$version_value" ]] || return 0
  version_value=$(_sys_display_escape "$version_value")
  _sys_label "$display_name:" "$version_value"
}

_sys_diag_render_disk() {
  local display_name="$1" target_path="$2"
  local disk_record filesystem total_kib used_kib available_kib used_percent
  disk_record=$(_sys_diag_disk_record "$target_path") || {
    _sys_label "$display_name:" "unavailable"
    return 0
  }
  IFS=$'\t' read -r \
    filesystem total_kib used_kib available_kib used_percent <<< "$disk_record"

  local REPLY
  if _sys_normalize_uint \
      "$total_kib" "$_SYS_DIAG_MAX_KIB_FOR_BYTES"; then
    total_kib="$REPLY"
    _sys_normalize_uint \
      "$used_kib" "$_SYS_DIAG_MAX_KIB_FOR_BYTES" || {
      _sys_label "$display_name:" "unavailable"
      return 0
    }
    used_kib="$REPLY"
    _sys_normalize_uint "$used_percent" 1000 || {
      _sys_label "$display_name:" "unavailable"
      return 0
    }
    used_percent="$REPLY"
    (( used_kib <= total_kib )) || {
      _sys_label "$display_name:" "unavailable"
      return 0
    }
    _sys_label "$display_name:" \
      "$(_sys_diag_format_bytes $(( used_kib * 1024 ))) used of $(_sys_diag_format_bytes $(( total_kib * 1024 ))) (${used_percent}%)"
  else
    _sys_label "$display_name:" "unavailable"
  fi
}

_sys_diag_render_package_records() {
  emulate -L zsh
  local MATCH MBEGIN MEND
  local -a match=() mbegin=() mend=()
  local package_output collection_rc
  package_output=$(_sys_diag_package_records)
  collection_rc=$?
  if (( collection_rc == 0 )); then
    local package_line package_label package_count
    local -a package_lines=()
    [[ -n "$package_output" ]] && package_lines=("${(@f)package_output}")
    for package_line in "${package_lines[@]}"; do
      IFS=$'\t' read -r package_label package_count <<< "$package_line"
      if [[ "$package_count" == unknown ]]; then
        package_count=unavailable
      elif [[ ! "$package_count" =~ '^[0-9]+$' ]]; then
        continue
      fi
      package_label=$(_sys_display_escape "$package_label")
      _sys_label "$package_label:" "$package_count"
    done
  fi

  local tool_count
  local -i count_rc=0
  tool_count=$(_sys_diag_npm_global_count) || count_rc=$?
  if (( count_rc != 3 )); then
    (( count_rc == 0 )) || tool_count=unavailable
    _sys_label "NPM global:" "$tool_count"
  fi

  count_rc=0
  tool_count=$(_sys_diag_pipx_count) || count_rc=$?
  if (( count_rc != 3 )); then
    (( count_rc == 0 )) || tool_count=unavailable
    _sys_label "pipx packages:" "$tool_count"
  fi
}

# stdout: the number of global npm packages. Status 3 when npm is not usable;
# 1 when its bounded listing fails. The options pin the layout that is counted;
# the user's npm configuration can select another one.
_sys_diag_npm_global_count() {
  _sys_tool_available npm || return 3
  local npm_output
  local -a npm_lines=()
  npm_output=$(
    _sys_run_native_probe 5 "$_SYS_DIAG_PROBE_MAX_BYTES" \
      npm list -g --depth=0 --no-json --no-long --no-parseable 2>/dev/null
  ) \
    || return 1
  [[ -n "$npm_output" ]] && npm_lines=("${(@f)npm_output}")
  (( ${#npm_lines} > 0 )) && npm_lines=("${npm_lines[@]:1}")
  if (( ${#npm_lines} == 1 )); then
    local child="${npm_lines[1]}"
    # npm uses this rendered child for an empty tree, never a package name.
    case "$child" in
      "(empty)"|"└── (empty)"|"\`-- (empty)"|"+-- (empty)") npm_lines=() ;;
    esac
  fi
  print -r -- "${#npm_lines}"
}

# stdout: the number of pipx applications. Status 3 when pipx is not usable;
# 1 when its bounded listing fails.
_sys_diag_pipx_count() {
  _sys_tool_available pipx || return 3
  local pipx_output
  local -a pipx_lines=()
  pipx_output=$(
    _sys_run_native_probe 5 "$_SYS_DIAG_PROBE_MAX_BYTES" \
      pipx list --short 2>/dev/null
  ) \
    || return 1
  [[ -n "$pipx_output" ]] && pipx_lines=("${(@f)pipx_output}")
  print -r -- "${#pipx_lines}"
}

# --- System information -----------------------------------------------------

_sys_info_usage() {
  print -u2 -r -- 'Usage: sys-info [--json] [-h|--help]'
  print -u2 -r -- 'Display read-only host, runtime, tool, and package information.'
  print -u2 -r -- '--json prints one zdx.sys-info.v1 JSON document on stdout.'
}

# REPLY: a normalized unsigned decimal, or empty when the value is not one.
_sys_diag_json_uint() {
  _sys_normalize_uint "${1-}" || REPLY=""
}

# stdout TSV row for JSON: key, path, filesystem, total, used, and available
# bytes, and used percent. Unavailable fields are empty.
_sys_diag_json_disk_row() {
  local disk_key="$1" target_path="$2" REPLY
  local disk_record filesystem total_kib used_kib available_kib used_percent
  local total_bytes="" used_bytes="" available_bytes="" percent=""
  [[ "$target_path" != *[[:cntrl:]]* ]] || target_path=""
  disk_record=$(_sys_diag_disk_record "$target_path" 2>/dev/null) \
    || disk_record=""
  IFS=$'\t' read -r \
    filesystem total_kib used_kib available_kib used_percent <<< "$disk_record"
  [[ "$filesystem" != *[[:cntrl:]]* ]] || filesystem=""
  if _sys_normalize_uint "$total_kib" "$_SYS_DIAG_MAX_KIB_FOR_BYTES"; then
    total_bytes=$(( REPLY * 1024 ))
  fi
  if _sys_normalize_uint "$used_kib" "$_SYS_DIAG_MAX_KIB_FOR_BYTES"; then
    used_bytes=$(( REPLY * 1024 ))
  fi
  if _sys_normalize_uint "$available_kib" "$_SYS_DIAG_MAX_KIB_FOR_BYTES"; then
    available_bytes=$(( REPLY * 1024 ))
  fi
  _sys_normalize_uint "$used_percent" 1000 && percent="$REPLY"
  print -r -- "$disk_key"$'\t'"$target_path"$'\t'"$filesystem"$'\t'"$total_bytes"$'\t'"$used_bytes"$'\t'"$available_bytes"$'\t'"$percent"
}

# Prints one zdx.sys-info.v1 JSON document built from the same typed host
# facts as the text report. Values that are unavailable are null.
_sys_info_json() {
  emulate -L zsh
  local MATCH MBEGIN MEND
  local REPLY value
  local os_display kernel_release architecture environment_name
  os_display=$(_sys_diag_os_name 2>/dev/null) || os_display=""
  [[ "$os_display" == Unknown ]] && os_display=""
  kernel_release=$(
    _sys_run_native_probe 3 65536 uname -r 2>/dev/null
  ) || kernel_release=""
  architecture=$(_sys_capability_value architecture) || architecture=""
  [[ "$architecture" == unknown ]] && architecture=""
  environment_name=$(_sys_capability_value environment) || environment_name=""

  local wsl_generation="" windows_version=""
  if [[ "$environment_name" == wsl ]]; then
    wsl_generation=$(_sys_wsl_diag_release 2>/dev/null) || wsl_generation=""
    windows_version=$(_sys_wsl_diag_windows_version 2>/dev/null) \
      || windows_version=""
  fi

  local memory_record total_bytes available_bytes swap_total_bytes swap_free_bytes
  memory_record=$(_sys_diag_memory_record 2>/dev/null) || memory_record=""
  IFS=$'\t' read -r total_bytes available_bytes \
    swap_total_bytes swap_free_bytes <<< "$memory_record"
  _sys_diag_json_uint "$total_bytes"; total_bytes="$REPLY"
  _sys_diag_json_uint "$available_bytes"; available_bytes="$REPLY"
  _sys_diag_json_uint "$swap_total_bytes"; swap_total_bytes="$REPLY"
  _sys_diag_json_uint "$swap_free_bytes"; swap_free_bytes="$REPLY"

  local cpu_record core_count cpu_model
  cpu_record=$(_sys_diag_cpu_record 2>/dev/null) || cpu_record=""
  IFS=$'\t' read -r core_count cpu_model <<< "$cpu_record"
  _sys_diag_json_uint "$core_count"; core_count="$REPLY"
  [[ "$cpu_model" == Unknown ]] && cpu_model=""

  local root_volume disk_rows
  root_volume=$(_sys_diag_root_volume 2>/dev/null) || root_volume="/"
  disk_rows="$(_sys_diag_json_disk_row root "$root_volume")"$'\n'"$(_sys_diag_json_disk_row home "$HOME")"

  local runtime_record uptime_seconds load_one load_five load_fifteen
  runtime_record=$(_sys_diag_runtime_record 2>/dev/null) || runtime_record=""
  IFS=$'\t' read -r uptime_seconds load_one load_five load_fifteen \
    <<< "$runtime_record"
  _sys_diag_json_uint "$uptime_seconds"; uptime_seconds="$REPLY"
  local load_pattern='^[0-9]{1,9}([.][0-9]{1,9})?$'
  [[ "$load_one" =~ $load_pattern ]] || load_one=""
  [[ "$load_five" =~ $load_pattern ]] || load_five=""
  [[ "$load_fifteen" =~ $load_pattern ]] || load_fifteen=""

  local zsh_version="" shell_path="${SHELL:-}"
  local -a match=() mbegin=() mend=()
  value=$(_sys_run_native_probe 3 65536 zsh --version 2>/dev/null) || value=""
  [[ "$value" =~ '^zsh ([0-9][0-9A-Za-z.-]{0,31})' ]] && zsh_version="${match[1]}"
  [[ "$shell_path" != *[[:cntrl:]]* ]] || shell_path=""

  local omz_installed=false omz_version=""
  if [[ -n "${ZSH:-}" && -d "$ZSH" ]]; then
    omz_installed=true
    if _sys_tool_available git; then
      omz_version=$(
        _sys_run_native_probe 3 65536 \
          git -C "$ZSH" describe --tags 2>/dev/null
      ) || omz_version=""
    fi
  fi

  local tool_spec tool_key tool_name tool_version
  local -a tool_rows=()
  for tool_spec in starship:starship git:git python:python3 uv:uv node:node \
    rust:rustc go:go docker:docker gcloud:gcloud terraform:terraform \
    opentofu:tofu kubectl:kubectl helm:helm; do
    tool_key="${tool_spec%%:*}"
    tool_name="${tool_spec#*:}"
    _sys_tool_available "$tool_name" || continue
    tool_version=$(_sys_diag_tool_version "$tool_name") || continue
    [[ -n "$tool_version" && "$tool_version" != *[[:cntrl:]]* ]] || continue
    tool_rows+=("$tool_key"$'\t'"$tool_version")
  done

  local package_output package_line package_label package_count package_key
  local -a package_rows=()
  if package_output=$(_sys_diag_package_records 2>/dev/null); then
    for package_line in "${(@f)package_output}"; do
      IFS=$'\t' read -r package_label package_count <<< "$package_line"
      if [[ "$package_count" == unknown ]]; then
        package_count=""
      elif [[ "$package_count" =~ '^[0-9]{1,9}$' ]]; then
        package_count=$(( 10#$package_count ))
      else
        continue
      fi
      case "$package_label" in
        "APT packages")       package_key=apt ;;
        "RPM packages")       package_key=rpm ;;
        "Pacman packages")    package_key=pacman ;;
        "APK packages")       package_key=apk ;;
        "Brew formulae")      package_key=brew_formulae ;;
        "Brew casks")         package_key=brew_casks ;;
        "Snap packages")      package_key=snap ;;
        "Installer packages") package_key=installer ;;
        *)                    continue ;;
      esac
      package_rows+=("$package_key"$'\t'"$package_count")
    done
  fi
  local -i count_rc=0
  value=$(_sys_diag_npm_global_count) || count_rc=$?
  (( count_rc == 3 )) || package_rows+=("npm_global"$'\t'"${value}")
  count_rc=0
  value=$(_sys_diag_pipx_count) || count_rc=$?
  (( count_rc == 3 )) || package_rows+=("pipx"$'\t'"${value}")

  local document
  document=$(_sys_jq \
    --arg os "$os_display" \
    --arg kernel "$kernel_release" \
    --arg architecture "$architecture" \
    --arg environment "$environment_name" \
    --arg wsl_generation "$wsl_generation" \
    --arg windows_version "$windows_version" \
    --arg memory_total "$total_bytes" \
    --arg memory_available "$available_bytes" \
    --arg swap_total "$swap_total_bytes" \
    --arg swap_free "$swap_free_bytes" \
    --arg cores "$core_count" \
    --arg cpu_model "$cpu_model" \
    --arg disks "$disk_rows" \
    --arg uptime "$uptime_seconds" \
    --arg load_one "$load_one" \
    --arg load_five "$load_five" \
    --arg load_fifteen "$load_fifteen" \
    --arg shell_path "$shell_path" \
    --arg zsh_version "$zsh_version" \
    --arg omz_installed "$omz_installed" \
    --arg omz_version "$omz_version" \
    --arg tools "${(F)tool_rows}" \
    --arg packages "${(F)package_rows}" \
    "$_SYS_JSON_DEFS"'{
      schema: "zdx.sys-info.v1",
      os: {
        name: ($os | str),
        kernel: ($kernel | str),
        architecture: ($architecture | str),
        environment: ($environment | str)
      },
      wsl: (if $environment == "wsl" then {
        generation: ($wsl_generation | str),
        windows_version: ($windows_version | str)
      } else null end),
      memory: {
        total_bytes: ($memory_total | num),
        available_bytes: ($memory_available | num)
      },
      swap: {
        total_bytes: ($swap_total | num),
        free_bytes: ($swap_free | num)
      },
      cpu: {logical_cores: ($cores | num), model: ($cpu_model | str)},
      disks: ($disks | rows | map({key: .[0], value: {
        path: (.[1] | str),
        filesystem: (.[2] | str),
        total_bytes: (.[3] | num),
        used_bytes: (.[4] | num),
        available_bytes: (.[5] | num),
        used_percent: (.[6] | num)
      }}) | from_entries),
      uptime_seconds: ($uptime | num),
      load_average: {
        one: ($load_one | num),
        five: ($load_five | num),
        fifteen: ($load_fifteen | num)
      },
      shell: {path: ($shell_path | str), zsh_version: ($zsh_version | str)},
      oh_my_zsh: {
        installed: ($omz_installed | flag),
        version: ($omz_version | str)
      },
      tools: ({starship: null, git: null, python: null, uv: null,
        node: null, rust: null, go: null, docker: null, gcloud: null,
        terraform: null, opentofu: null, kubectl: null, helm: null}
        + ($tools | rows | map({key: .[0], value: .[1]}) | from_entries)),
      packages: ($packages | rows
        | map({key: .[0], value: (.[1] | num)}) | from_entries)
    }') || {
    _sys_error "jq could not build the sys-info JSON document."
    return 1
  }
  print -r -- "$document"
}

sys-info() {
  emulate -L zsh
  local MATCH MBEGIN MEND
  local -a match=() mbegin=() mend=()
  local -i json=0
  case "${1:-}" in
    -h|--help)
      (( $# == 1 )) || {
        _sys_error "--help must be the only argument."
        return 2
      }
      _sys_info_usage
      return 0
      ;;
    --json) json=1 ;;
    "")
      (( $# == 0 )) || {
        _sys_error "sys-info accepts no positional arguments."
        return 2
      }
      ;;
    *)
      _sys_unexpected_argument sys-info "$1"
      return 2
      ;;
  esac
  (( $# <= 1 )) || {
    if (( json )); then
      _sys_error "--json must be the only argument."
    else
      _sys_error "sys-info accepts no positional arguments."
    fi
    return 2
  }

  _sys_capabilities_refresh_for_command || {
    _sys_error "Unable to detect host capabilities."
    return 1
  }
  if (( json )); then
    _sys_json_require || return 1
    _sys_info_json
    return
  fi

  _sys_header "System Information"

  local os_display kernel_release architecture environment_name
  os_display=$(_sys_diag_os_name) || os_display="Unknown"
  kernel_release=$(
    _sys_run_native_probe 3 65536 uname -r 2>/dev/null
  ) || kernel_release="Unknown"
  architecture=$(_sys_capability_value architecture) || architecture="unknown"
  environment_name=$(_sys_capability_value environment) || environment_name="native"

  _sys_label "OS:" "$(_sys_display_escape "$os_display")"
  _sys_label "Kernel:" "$(_sys_display_escape "$kernel_release")"
  _sys_label "Architecture:" "$(_sys_display_escape "$architecture")"
  # An identifier such as native; a Turkish locale would capitalize i as İ.
  local environment_label=""
  () { local LC_ALL=C; environment_label="${environment_name:u}" }
  _sys_label "Environment:" "$environment_label"

  if [[ "$environment_name" == "wsl" ]]; then
    local wsl_release windows_version
    wsl_release=$(_sys_wsl_diag_release 2>/dev/null) || wsl_release="unavailable"
    _sys_label "WSL:" "$wsl_release"
    windows_version=$(_sys_wsl_diag_windows_version 2>/dev/null) \
      || windows_version=""
    [[ -n "$windows_version" ]] \
      && _sys_label "Windows:" "$(_sys_display_escape "$windows_version")"
  fi

  local memory_record total_bytes available_bytes swap_total_bytes swap_free_bytes
  memory_record=$(_sys_diag_memory_record 2>/dev/null) || memory_record=""
  IFS=$'\t' read -r total_bytes available_bytes \
    swap_total_bytes swap_free_bytes <<< "$memory_record"
  if [[ "$total_bytes" =~ '^[0-9]+$' \
    && "$available_bytes" =~ '^[0-9]+$' ]]; then
    _sys_label "Memory:" \
      "$(_sys_diag_format_bytes "$total_bytes") total, $(_sys_diag_format_bytes "$available_bytes") available"
  else
    _sys_label "Memory:" "unavailable"
  fi
  if [[ "$swap_total_bytes" =~ '^[0-9]+$' \
    && "$swap_free_bytes" =~ '^[0-9]+$' ]]; then
    _sys_label "Swap:" \
      "$(_sys_diag_format_bytes "$swap_total_bytes") total, $(_sys_diag_format_bytes "$swap_free_bytes") free"
  else
    _sys_label "Swap:" "unavailable"
  fi

  local cpu_record core_count cpu_model
  cpu_record=$(_sys_diag_cpu_record 2>/dev/null) || cpu_record=""
  IFS=$'\t' read -r core_count cpu_model <<< "$cpu_record"
  local REPLY=""
  if [[ "$core_count" =~ '^[0-9]+$' ]] \
    && _sys_count_noun "$core_count" "logical core"; then
    _sys_label "CPU:" \
      "$REPLY — $(_sys_display_escape "${cpu_model:-Unknown}")"
  elif [[ -n "$cpu_model" && "$cpu_model" != Unknown ]]; then
    _sys_label "CPU:" "logical cores unavailable — $(_sys_display_escape "$cpu_model")"
  else
    _sys_label "CPU:" "unavailable"
  fi

  local root_volume root_label="Disk (/)"
  root_volume=$(_sys_diag_root_volume 2>/dev/null) || root_volume="/"
  [[ "$root_volume" == / ]] || root_label="Disk (Data)"
  _sys_diag_render_disk "$root_label" "$root_volume"
  _sys_diag_render_disk "Disk (HOME)" "$HOME"

  local runtime_record uptime_seconds load_one load_five load_fifteen
  runtime_record=$(_sys_diag_runtime_record 2>/dev/null) || runtime_record=""
  IFS=$'\t' read -r uptime_seconds load_one load_five load_fifteen \
    <<< "$runtime_record"
  local uptime_display=""
  if [[ "$uptime_seconds" =~ '^[0-9]+$' ]] \
    && uptime_display=$(_sys_diag_format_uptime "$uptime_seconds"); then
    _sys_label "Uptime:" "$uptime_display"
  else
    _sys_label "Uptime:" "unavailable"
  fi
  if [[ -n "$load_one" && -n "$load_five" && -n "$load_fifteen" ]]; then
    _sys_label "Load:" \
      "$load_one $load_five $load_fifteen (1m 5m 15m)"
  else
    _sys_label "Load:" "unavailable"
  fi

  _sys_blank
  local zsh_version
  zsh_version=$(
    _sys_run_native_probe 3 65536 zsh --version 2>/dev/null
  ) || zsh_version="unknown"
  _sys_label "Shell:" \
    "$(_sys_display_escape "${SHELL:-zsh}") ($(_sys_display_escape "$zsh_version"))"
  if [[ -n "${ZSH:-}" && -d "$ZSH" ]]; then
    local omz_version="installed"
    if _sys_tool_available git; then
      omz_version=$(
        _sys_run_native_probe 3 65536 \
          git -C "$ZSH" describe --tags 2>/dev/null
      ) \
        || omz_version="installed"
    fi
    _sys_label "Oh My Zsh:" "$(_sys_display_escape "$omz_version")"
  fi
  _sys_diag_render_tool "Starship" starship

  _sys_blank
  _sys_diag_render_tool "Git" git
  _sys_diag_render_tool "Python" python3
  _sys_diag_render_tool "uv" uv
  _sys_diag_render_tool "Node.js" node
  _sys_diag_render_tool "Rust" rustc
  _sys_diag_render_tool "Go" go
  _sys_diag_render_tool "Docker" docker
  _sys_diag_render_tool "gcloud" gcloud
  _sys_diag_render_tool "Terraform" terraform
  _sys_diag_render_tool "OpenTofu" tofu
  _sys_diag_render_tool "kubectl" kubectl
  _sys_diag_render_tool "Helm" helm

  _sys_blank
  _sys_diag_render_package_records
  return 0
}

# --- System health ----------------------------------------------------------

_sys_health_usage() {
  print -u2 -r -- 'Usage: sys-health [-h|--help]'
  print -u2 -r -- 'Run portable read-only disk, memory, process, and service checks.'
}

_sys_diag_health_disk() {
  local display_name="$1" disk_record="$2"
  local filesystem total_kib used_kib available_kib used_percent
  IFS=$'\t' read -r \
    filesystem total_kib used_kib available_kib used_percent <<< "$disk_record"

  local REPLY
  _sys_normalize_uint "$used_percent" 1000 || {
    _sys_dim "$display_name disk usage unavailable"
    return 3
  }
  used_percent="$REPLY"

  if (( used_percent >= 90 )); then
    _sys_error "$display_name disk at ${used_percent}% — critically low"
    return 1
  elif (( used_percent >= 80 )); then
    _sys_warn "$display_name disk at ${used_percent}% — getting full"
    return 1
  fi

  _sys_success "$display_name disk at ${used_percent}%"
  return 0
}

# Lists launchd jobs that last ended by a signal. They are advisory, never
# health issues: a signal usually means that macOS or the user stopped the
# job, not that it failed.
_sys_diag_render_signaled_services() {
  local signaled_output="" REPLY
  local -i collection_rc=0
  signaled_output=$(_sys_diag_signaled_service_records 2>/dev/null) \
    || collection_rc=$?
  (( collection_rc == 0 )) && [[ -n "$signaled_output" ]] || return 0
  local -a signaled_lines=("${(@f)signaled_output}")
  _sys_count_noun "${#signaled_lines}" job
  _sys_info "$REPLY last ended by a signal (advisory, not counted as an issue):"
  local signaled_line service_name signal_detail signal_number signal_name
  local -i shown=0
  for signaled_line in "${signaled_lines[@]}"; do
    (( ++shown <= 10 )) || break
    IFS=$'\t' read -r service_name signal_detail <<< "$signaled_line"
    signal_number="${signal_detail#signal=}"
    signal_name=""
    [[ "$signal_number" == <-> ]] && (( signal_number < ${#signals} )) \
      && signal_name="${signals[signal_number + 1]}"
    _sys_dim "$(_sys_display_escape "$service_name"): signal $(_sys_display_escape "$signal_number")${signal_name:+ (SIG$signal_name)}"
  done
  if (( ${#signaled_lines} > 10 )); then
    _sys_count_noun "$(( ${#signaled_lines} - 10 ))" job
    _sys_dim "… and $REPLY more"
  fi
  return 0
}

sys-health() {
  emulate -L zsh
  local MATCH MBEGIN MEND
  local -a match=() mbegin=() mend=()
  case "${1:-}" in
    -h|--help)
      (( $# == 1 )) || {
        _sys_error "--help must be the only argument."
        return 2
      }
      _sys_health_usage
      return 0
      ;;
    "")
      (( $# == 0 )) || {
        _sys_error "sys-health accepts no positional arguments."
        return 2
      }
      ;;
    *)
      _sys_unexpected_argument sys-health "$1"
      return 2
      ;;
  esac
  (( $# <= 1 )) || {
    _sys_error "sys-health accepts no positional arguments."
    return 2
  }

  _sys_capabilities_refresh_for_command || {
    _sys_error "Unable to detect host capabilities."
    return 1
  }

  _sys_header "System Health Check"
  local -i issues=0
  local collection_rc

  _sys_info "Checking disk space..."
  local root_volume root_name="Root"
  root_volume=$(_sys_diag_root_volume 2>/dev/null) || root_volume="/"
  [[ "$root_volume" == / ]] || root_name="Data"
  local root_disk home_disk root_filesystem home_filesystem
  root_disk=$(_sys_diag_disk_record "$root_volume") || root_disk=""
  home_disk=$(_sys_diag_disk_record "$HOME") || home_disk=""
  root_filesystem="${root_disk%%$'\t'*}"
  home_filesystem="${home_disk%%$'\t'*}"

  _sys_diag_health_disk "$root_name" "$root_disk"
  collection_rc=$?
  (( collection_rc == 1 )) && (( issues++ ))
  if [[ -n "$home_filesystem" && "$home_filesystem" != "$root_filesystem" ]]; then
    _sys_diag_health_disk "Home" "$home_disk"
    collection_rc=$?
    (( collection_rc == 1 )) && (( issues++ ))
  fi

  _sys_info "Checking inode usage..."
  local inode_percent
  inode_percent=$(_sys_diag_inode_percent "$root_volume") || inode_percent=""
  local REPLY
  if _sys_normalize_uint "$inode_percent" 100; then
    inode_percent="$REPLY"
    if (( inode_percent >= 90 )); then
      _sys_error "Inodes at ${inode_percent}% — critically low"
      (( issues++ ))
    elif (( inode_percent >= 80 )); then
      _sys_warn "Inodes at ${inode_percent}%"
      (( issues++ ))
    else
      _sys_success "Inodes at ${inode_percent}%"
    fi
  else
    _sys_dim "Inode usage unavailable"
  fi

  _sys_info "Checking memory..."
  local memory_record total_bytes available_bytes swap_total_bytes swap_free_bytes
  memory_record=$(_sys_diag_memory_record 2>/dev/null) || memory_record=""
  IFS=$'\t' read -r total_bytes available_bytes \
    swap_total_bytes swap_free_bytes <<< "$memory_record"
  local memory_percent
  memory_percent=$(
    _sys_diag_usage_percent "$total_bytes" "$available_bytes"
  ) || memory_percent=""
  if [[ -n "$memory_percent" ]]; then
    if (( memory_percent >= 90 )); then
      _sys_error "Memory at ${memory_percent}% — critically high"
      (( issues++ ))
    elif (( memory_percent >= 80 )); then
      _sys_warn "Memory at ${memory_percent}%"
      (( issues++ ))
    else
      _sys_success "Memory at ${memory_percent}%"
    fi
  else
    _sys_dim "Memory usage unavailable"
  fi

  local swap_percent=""
  if [[ "$swap_total_bytes" == <-> && "$swap_total_bytes" != 0 ]]; then
    swap_percent=$(
      _sys_diag_usage_percent "$swap_total_bytes" "$swap_free_bytes"
    ) || swap_percent=""
  fi
  if [[ -n "$swap_percent" ]]; then
    if (( swap_percent >= 80 )); then
      _sys_warn "Swap at ${swap_percent}% — high usage"
      (( issues++ ))
    else
      _sys_success "Swap at ${swap_percent}%"
    fi
  elif [[ "$swap_total_bytes" == "0" ]]; then
    _sys_dim "No swap configured"
  else
    _sys_dim "Swap usage unavailable"
  fi

  _sys_info "Checking for zombie processes..."
  local zombie_output
  zombie_output=$(_sys_diag_zombie_records 2>/dev/null)
  collection_rc=$?
  if (( collection_rc == 0 )); then
    local -a zombie_lines=()
    [[ -n "$zombie_output" ]] && zombie_lines=("${(@f)zombie_output}")
    if (( ${#zombie_lines} == 0 )); then
      _sys_success "No zombie processes"
    else
      _sys_count_noun "${#zombie_lines}" "zombie process" "zombie processes"
      _sys_warn "$REPLY found"
      local zombie_line zombie_pid zombie_command
      for zombie_line in "${zombie_lines[@]}"; do
        IFS=$'\t' read -r zombie_pid zombie_command <<< "$zombie_line"
        [[ "$zombie_pid" =~ '^[0-9]+$' ]] || continue
        _sys_dim "PID $zombie_pid: $(_sys_display_escape "$zombie_command")"
      done
      (( issues++ ))
    fi
  else
    _sys_dim "Zombie process check unavailable"
  fi

  local service_manager
  service_manager=$(_sys_capability_value service_manager) \
    || service_manager="unavailable"
  if [[ "$service_manager" == "unavailable" ]]; then
    _sys_dim "Service health backend unavailable"
    if _sys_has_capability "environment:wsl"; then
      _sys_dim "WSL systemd can be enabled through /etc/wsl.conf when supported."
    fi
  else
    _sys_info "Checking ${service_manager} services..."
    local failed_service_output
    failed_service_output=$(_sys_diag_failed_service_records 2>/dev/null)
    collection_rc=$?
    if (( collection_rc == 0 )); then
      local -a failed_service_lines=()
      [[ -n "$failed_service_output" ]] \
        && failed_service_lines=("${(@f)failed_service_output}")
      if (( ${#failed_service_lines} == 0 )); then
        _sys_success "No failed services"
      else
        _sys_count_noun "${#failed_service_lines}" "failed service"
        _sys_warn "$REPLY"
        local service_line service_name service_detail
        for service_line in "${failed_service_lines[@]}"; do
          IFS=$'\t' read -r service_name service_detail <<< "$service_line"
          _sys_dim "$(_sys_display_escape "$service_name"): $(_sys_display_escape "$service_detail")"
        done
        (( issues++ ))
      fi
    else
      _sys_dim "Service health query unavailable"
    fi
    _sys_diag_render_signaled_services
  fi

  _sys_info "Checking for recent OOM events..."
  local oom_count
  oom_count=$(_sys_diag_oom_event_count 2>/dev/null)
  collection_rc=$?
  if (( collection_rc == 0 )) && [[ "$oom_count" =~ '^[0-9]+$' ]]; then
    if (( oom_count > 0 )); then
      _sys_count_noun "$oom_count" "OOM event"
      _sys_warn "$REPLY in the available kernel log"
      (( issues++ ))
    else
      _sys_success "No OOM events in the available kernel log"
    fi
  elif (( collection_rc == 3 )); then
    _sys_not_applicable "Kernel OOM log: not applicable on this platform"
  else
    _sys_dim "Kernel OOM log unavailable without additional access"
  fi

  if [[ "$service_manager" == "systemd" ]]; then
    local journal_size
    journal_size=$(_sys_diag_journal_size 2>/dev/null) || journal_size=""
    [[ -n "$journal_size" ]] \
      && _sys_dim "Journal using $(_sys_display_escape "$journal_size")"
  fi

  local reboot_reason
  reboot_reason=$(_sys_diag_pending_reboot 2>/dev/null)
  collection_rc=$?
  if (( collection_rc == 0 )); then
    _sys_warn "System reboot is pending"
    [[ -n "$reboot_reason" ]] \
      && _sys_dim "Packages: $(_sys_display_escape "$reboot_reason")"
    (( issues++ ))
  fi

  _sys_blank
  if (( issues == 0 )); then
    _sys_success "System health: all available checks passed."
  else
    _sys_count_noun "$issues" issue
    _sys_warn "System health: $REPLY found — review the output above."
  fi
  return 0
}

typeset -g _SYS_DIAG_SOURCED=1
typeset -g +x _SYS_DIAG_SOURCED
