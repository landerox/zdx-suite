#!/usr/bin/env zsh
# =============================================================================
# System Suite: public loader and command router
# =============================================================================
#
# Public loader and command router for host maintenance workflows.
# Usage: sys-menu [subcommand [arguments...]]
#

if [[ "${_SYS_MENU_SOURCED:-}" == 1 ]] \
  && (( ${+functions[sys-menu]} && ${+functions[_sys_interactive]} && ${+functions[_sys_dispatch]} )); then
  typeset -g +x _SYS_MENU_SOURCED
  return 0 2>/dev/null || exit 0
fi
unset _SYS_MENU_SOURCED

typeset _sys_menu_loader_dir="${${(%):-%x}:A:h}"

_sys_menu_source_module() {
  emulate -L zsh
  unsetopt aliases
  local module_name="$1"
  local candidate="${_sys_menu_loader_dir}/sys/${module_name}"
  [[ "$module_name" == sys-common.zsh ]] && candidate="${_sys_menu_loader_dir}/$module_name"
  # Zsh may load the compiled companion in place of its source.
  local file
  for file in "$candidate" "$candidate.zwc"; do
    [[ "$file" == "$candidate" || -e "$file" || -L "$file" ]] || continue
    [[ -f "$file" && -r "$file" && ! -L "$file" && "$file" == "${file:A}" ]] \
      || return 1
  done
  builtin source "$candidate" || return $?
  # Guard names are ASCII. A Turkish locale would turn i into a dotted capital.
  local sentinel=""
  () {
    local LC_ALL=C
    sentinel="_${${module_name:t:r:u}//-/_}"
  }
  [[ "$module_name" == adapters/* ]] && sentinel+="_ADAPTER"
  sentinel+="_SOURCED"
  [[ "${(P)sentinel}" == 1 && "${parameters[$sentinel]-}" != *export* ]]
}

# --- Load common helpers first ----------------------------------------------

typeset -i _sys_menu_load_rc=0
_sys_menu_source_module "sys-common.zsh" || _sys_menu_load_rc=$?
if (( _sys_menu_load_rc != 0 )); then
  print -u2 -r -- "sys-menu.zsh: failed to load sys-common.zsh"
  {
    return $_sys_menu_load_rc 2>/dev/null || exit $_sys_menu_load_rc
  } always {
    unset -f _sys_menu_source_module
    unset _sys_menu_load_rc _sys_menu_loader_dir
  }
fi

# --- Load capability adapters and feature modules ---------------------------
# The update step modules load before the sys-update.zsh orchestrator that
# consumes their step commands and applicability predicates.

typeset _sys_menu_module
for _sys_menu_module in \
  sys-capabilities.zsh \
  adapters/sys-linux.zsh \
  adapters/sys-wsl.zsh \
  adapters/sys-macos.zsh \
  sys-update-apt-keys.zsh \
  sys-update-apt.zsh \
  sys-update-packages.zsh \
  sys-update-git.zsh \
  sys-update-tools.zsh \
  sys-update.zsh \
  sys-clean.zsh \
  sys-diag.zsh \
  sys-wsl-config.zsh \
  sys-shell-diag.zsh \
  sys-telemetry.zsh \
  sys-services.zsh \
  sys-processes.zsh \
  sys-ports.zsh; do
  _sys_menu_load_rc=0
  _sys_menu_source_module "$_sys_menu_module" || _sys_menu_load_rc=$?
  if (( _sys_menu_load_rc != 0 )); then
    print -u2 -r -- \
      "sys-menu.zsh: failed to load ${_sys_menu_module}"
    {
      return $_sys_menu_load_rc 2>/dev/null || exit $_sys_menu_load_rc
    } always {
      unset -f _sys_menu_source_module
      unset _sys_menu_load_rc _sys_menu_loader_dir _sys_menu_module
    }
  fi
done

unset -f _sys_menu_source_module
unset _sys_menu_load_rc _sys_menu_module _sys_menu_loader_dir

# =============================================================================
# SYSTEM MENU
# =============================================================================

_sys_usage() {
  print -u2 -r -- "Usage: sys-menu [<subcommand> [arguments...]] [-h|--help]"
  print -u2 -r -- "With no arguments, open the interactive System menu."
  print -u2 -r -- "  -h, --help  Show this help and exit."
  print -u2 -r -- ""
  print -u2 -r -- "Inspection:"
  print -u2 -r -- \
    "  sys-info, sys-health, sys-wsl, sys-startup, sys-telemetry"
  print -u2 -r -- ""
  print -u2 -r -- "Services and processes:"
  print -u2 -r -- \
    "  sys-services, sys-ports, sys-processes"
  print -u2 -r -- ""
  print -u2 -r -- "System updates:"
  print -u2 -r -- \
    "  update-system, update-apt, update-brew, update-snap"
  print -u2 -r -- ""
  print -u2 -r -- "Developer tools:"
  print -u2 -r -- \
    "  update-gcloud, update-awscli, update-node, update-rust,"
  print -u2 -r -- \
    "  update-uv-system, update-pipx, update-starship, update-fzf,"
  print -u2 -r -- \
    "  update-omz, update-zsh-plugins"
  print -u2 -r -- ""
  print -u2 -r -- "Destructive maintenance:"
  print -u2 -r -- \
    "  clean-system, clean-journal, clean-snaps"
  print -u2 -r -- ""
  print -u2 -r -- \
    "Arguments after a subcommand are forwarded unchanged to that command."
  print -u2 -r -- \
    "Use '<subcommand> --help' for command-specific modes and safety flags."
  print -u2 -r -- \
    "Broad destructive workflows provide --dry-run and explicit confirmation."
  print -u2 -r -- \
    "sys-info and sys-wsl accept --json for one JSON document on stdout."
  print -u2 -r -- \
    "update-system includes remote-code updates; use --safe-only to exclude them."
}

# stdout records: label|command|description
_sys_menu_rows_build() {
  _sys_menu_section \
    "Inspection" "Inspect the host, the shell, and local command history." \
    || return $?
  _sys_menu_entry \
    "Show System Info" "sys-info" \
    "Inspect OS, kernel, memory, tools, packages, and WSL state." || return $?
  _sys_menu_entry \
    "Run Health Check" "sys-health" \
    "Check disk, memory, processes, and service health." \
    || return $?
  _sys_menu_entry \
    "Review WSL Configuration" "sys-wsl" \
    "Review wsl.conf, .wslconfig, MTU, and disk compaction steps on WSL." \
    || return $?
  _sys_menu_entry \
    "Measure Startup Time" "sys-startup" \
    "Benchmark and profile interactive Zsh startup." || return $?
  _sys_menu_entry \
    "Browse Command History" "sys-telemetry" \
    "Browse command timings and results or confirm clearing the log." || return $?

  _sys_menu_section \
    "Services and Processes" "Inspect services and processes before changing their state." \
    || return $?
  _sys_menu_entry \
    "Manage Services" "sys-services" \
    "Inspect or control services through the systemd or launchd backend." \
    || return $?
  _sys_menu_entry \
    "Resolve Locked Ports" "sys-ports" \
    "Inspect listeners and confirm process termination when needed." || return $?
  _sys_menu_entry \
    "Manage Processes" "sys-processes" \
    "Inspect processes and confirm SIGTERM or SIGKILL actions." || return $?

  _sys_menu_section \
    "System Updates" "Operating-system and package-manager updates." \
    || return $?
  _sys_menu_entry \
    "Update System and Tools" "update-system" \
    "Update packages and tools (--safe-only skips remote-code steps)." \
    || return $?
  _sys_menu_entry \
    "Update APT Packages" "update-apt" \
    "Refresh indexes, upgrade packages, and remove unused dependencies." \
    || return $?
  _sys_menu_entry \
    "Update Homebrew Packages" "update-brew" \
    "Refresh formulae, upgrade installed packages, and clean old versions." \
    || return $?
  _sys_menu_entry \
    "Update Snap Packages" "update-snap" \
    "Refresh installed snaps when the snapd runtime is available." || return $?

  _sys_menu_section \
    "Developer Tools" "SDK, runtime, shell, prompt, and CLI updates." \
    || return $?
  _sys_menu_entry \
    "Update Google Cloud SDK" "update-gcloud" \
    "Update installed gcloud components when not package-managed." || return $?
  _sys_menu_entry \
    "Update AWS CLI" "update-awscli" \
    "Use the package manager or show the official manual steps." \
    || return $?
  _sys_menu_entry \
    "Update Node.js" "update-node" \
    "Install and activate the latest LTS as the default via fnm or nvm." || return $?
  _sys_menu_entry \
    "Update Rust Toolchains" "update-rust" \
    "Update rustup and installed Rust toolchains." || return $?
  _sys_menu_entry \
    "Update uv" "update-uv-system" \
    "Update uv through Homebrew or its supported self-updater." || return $?
  _sys_menu_entry \
    "Update pipx Packages" "update-pipx" \
    "Upgrade every globally installed pipx package." || return $?
  _sys_menu_entry \
    "Update Starship" "update-starship" \
    "Update the Starship prompt using its detected installation method." \
    || return $?
  _sys_menu_entry \
    "Update fzf" "update-fzf" \
    "Update the fuzzy finder; Git-owned copies require explicit trust." \
    || return $?
  _sys_menu_entry \
    "Update Oh My Zsh" "update-omz" \
    "Review the upstream source and update the Oh My Zsh checkout." \
    || return $?
  _sys_menu_entry \
    "Update Zsh Plugins" "update-zsh-plugins" \
    "Review upstream sources and update Git-installed plugins and themes." \
    || return $?

  _sys_menu_section \
    "Destructive Maintenance" \
    "Review cleanup plans before removing local data." || return $?
  _sys_menu_entry \
    "Clean System" "clean-system" \
    "Review and remove caches, temp files, old logs and old tool versions." \
    || return $?
  _sys_menu_entry \
    "Clean Systemd Journal" "clean-journal" \
    "Preview and remove systemd journal entries older than three days." \
    || return $?
  _sys_menu_entry \
    "Clean Snap Revisions" "clean-snaps" \
    "Preview and remove disabled Snap revisions." || return $?
}

_sys_menu_rows() {
  local rows_output
  rows_output=$(_sys_menu_rows_build) || return $?

  local -a rows=()
  [[ -n "$rows_output" ]] && rows=("${(@f)rows_output}")
  (( ${#rows[@]} > 0 )) || {
    _sys_error "The System menu did not produce any valid rows."
    return 1
  }

  print -r -- "${(F)rows}"
}

_sys_menu_context() {
  local os_name environment_name package_manager service_manager
  os_name=$(_sys_capability_value "os") || return 1
  environment_name=$(_sys_capability_value "environment") || return 1
  package_manager=$(_sys_capability_value "package_manager") || return 1
  service_manager=$(_sys_capability_value "service_manager") || return 1

  local context="OS: $os_name | Environment: $environment_name"
  context+=" | Packages: $package_manager | Services: $service_manager"
  _sys_display_escape "$context"
}

# Return the reviewed token in the caller's local variable. No picker options
# or temporary state may surround the public command that runs afterwards.
_sys_menu_select() {
  emulate -L zsh
  local REPLY
  # First, because the check for fzf would take a snapshot of its own.
  _sys_capabilities_refresh || {
    _sys_error "Unable to detect host capabilities."
    return 1
  }
  if ! _sys_tool_available fzf; then
    _sys_error "fzf is required for the interactive System menu."
    _sys_info \
      "Install fzf with your platform package manager, or run a direct subcommand."
    return 1
  fi

  local rows_output
  rows_output=$(_sys_menu_rows) || return $?
  local -a menu_rows=("${(@f)rows_output}")

  local context
  context=$(_sys_menu_context) || {
    _sys_error "Unable to render host capability context."
    return 1
  }
  local header="${context}"$'\n''Type to filter | Enter run | Esc cancel | Ctrl-/ details'

  local selected="" snapshot_row="" command_name=""
  local -i fzf_status=0 snapshot_match=0 row_index=0 section_row=0
  local -a start_options=()
  while true; do
    # Section rows are not actions. The cursor starts on the first action, and
    # a selected section row reopens the menu on the first action below it.
    start_options=()
    if typeset -f _zdx_fzf_start_row_option &>/dev/null \
      && _zdx_fzf_start_row_option --after "$section_row" "${menu_rows[@]}"; then
      start_options=("$REPLY")
    elif (( section_row )); then
      return 0
    fi

    fzf_status=0
    _sys_fzf_capture \
      --prompt='sys > ' \
      --header="$header" \
      --bind='ctrl-/:toggle-preview' \
      "${start_options[@]}" \
      < <(printf "%s\n" "${menu_rows[@]}") || fzf_status=$?
    selected="$REPLY"

    if (( fzf_status != 0 )); then
      (( fzf_status == 1 || fzf_status == 130 )) && return 0
      _sys_error \
        "Unable to open the interactive System menu (status $fzf_status)."
      return 1
    fi

    [[ -z "$selected" ]] && return 0
    snapshot_match=0
    row_index=0
    for snapshot_row in "${menu_rows[@]}"; do
      (( ++row_index ))
      if [[ "$snapshot_row" == "$selected" ]]; then
        snapshot_match=$row_index
        break
      fi
    done
    (( snapshot_match )) || {
      _sys_error "The selected System action was not in the menu snapshot."
      return 1
    }

    command_name="${${selected#*|}%%|*}"
    [[ "$command_name" == ":" ]] || break
    section_row=$snapshot_match
  done

  _sys_selected_command="$command_name"
}

_sys_interactive() {
  local _sys_selected_command=""
  _sys_menu_select || return $?
  [[ -n "$_sys_selected_command" ]] || return 0
  _sys_info "Executing: $_sys_selected_command"
  _sys_dispatch "$_sys_selected_command"
}

sys-menu() {
  if (( $# == 0 )); then
    _sys_interactive
    return $?
  fi
  case "$1" in
    ""|*:*)
      _sys_error "Invalid command argument. Use 'sys-menu --help'."
      return 2
      ;;
    -h|--help)
      (( $# == 1 )) || {
        _sys_error "--help must be the only argument."
        return 2
      }
      _sys_usage
      ;;
    -*)
      _sys_error "Unknown option: $1"
      return 2
      ;;
    *)
      _sys_dispatch "$@"
      ;;
  esac
}

typeset -g _SYS_MENU_SOURCED=1
typeset -g +x _SYS_MENU_SOURCED
