#!/usr/bin/env zsh
# =============================================================================
# System Update Packages: Homebrew, Snap, and native package backends
# =============================================================================
#
# Loaded by sys-menu.zsh after sys-common.zsh and the platform adapters.
# Safe to re-source; defines functions only.
#

if [[ "${_SYS_UPDATE_PACKAGES_SOURCED:-}" == 1 ]] \
  && (( ${+functions[_sys_brew_update_phases]} )); then
  typeset -g +x _SYS_UPDATE_PACKAGES_SOURCED
  return 0 2>/dev/null || exit 0
fi
unset _SYS_UPDATE_PACKAGES_SOURCED

update-brew() {
  emulate -L zsh
  local REPLY
  local -a reply=()
  _sys_update_parse_plan_flags update-brew "$@" || return $?
  [[ "$REPLY" == "help" ]] && return 0
  local -i dry_run="${reply[1]}" assume_yes="${reply[2]}"
  local -i program_rc=0 authorization_rc=0

  _sys_update_tool_program brew Homebrew || program_rc=$?
  (( program_rc == 3 )) && return 0
  (( program_rc == 0 )) || return 1
  local brew_program="$REPLY" brew_fingerprint brew_version brew_prefix
  local -x HOMEBREW_CURL_RETRIES=0
  local -x HOMEBREW_NO_ANALYTICS=1
  local -x HOMEBREW_NO_ENV_HINTS=1
  # Do not let a runner or caller suppress the explicit metadata refresh or
  # inject an askpass program. The mutation phases set their own fixed policy.
  local HOMEBREW_NO_AUTO_UPDATE SUDO_ASKPASS
  unset HOMEBREW_NO_AUTO_UPDATE SUDO_ASKPASS
  _sys_update_program_fingerprint "$brew_program" || {
    _sys_update_owner_failure "$?" "Homebrew executable failed identity and checksum validation."
    return $?
  }
  brew_fingerprint="$REPLY"
  _sys_update_probe_version 5 "$brew_program" --version || {
    _sys_update_owner_failure "$?" "Homebrew version probe failed; refusing delegation."
    return $?
  }
  brew_version="$REPLY"
  _sys_update_homebrew_prefix "$brew_program" || {
    _sys_update_owner_failure "$?" "Homebrew installation prefix could not be verified."
    return $?
  }
  brew_prefix="$REPLY"
  _sys_header "Homebrew Update Plan"
  _sys_label "Owner:" "$brew_program ($brew_version)"
  _sys_label "Prefix:" "$brew_prefix"
  _sys_label "Scope:" "Dynamic native Homebrew transaction for installed formulae and casks"
  _sys_label "Command:" "${(q)brew_program} update"
  _sys_label "Command:" "${(q)brew_program} upgrade --no-ask"
  _sys_label "Command:" "${(q)brew_program} autoremove"
  _sys_label "Command:" "${(q)brew_program} cleanup"
  _sys_warn "Homebrew selects current package candidates, unused dependencies, and old versions at execution time."
  _sys_dim "Removal scope: Homebrew-owned unused dependencies and superseded versions; package candidates are not an immutable transaction."
  _sys_update_brew_removal_preview "$brew_program" || return $?
  if (( dry_run )); then
    _sys_report_result planned "Homebrew phases; no mutation executed"
    return 0
  fi
  _sys_update_owner_authorize "$assume_yes" Homebrew || authorization_rc=$?
  (( authorization_rc == 3 )) && return 0
  (( authorization_rc == 0 )) || return "$authorization_rc"
  _sys_update_program_revalidate brew "$brew_program" "$brew_fingerprint" || {
    _sys_update_owner_failure "$?" "The reviewed Homebrew executable changed; refusing delegation."
    return $?
  }
  _sys_update_homebrew_prefix "$brew_program" || {
    _sys_update_owner_failure "$?" "Homebrew prefix revalidation failed."
    return $?
  }
  [[ "$REPLY" == "$brew_prefix" ]] || {
    _sys_error "The reviewed Homebrew prefix changed; refusing delegation."
    return 1
  }
  local askpass_program=""
  if _sys_has_capability "os:darwin"; then
    _sys_brew_askpass_program || {
      _sys_error \
        "The fixed askpass guard is unavailable: /usr/bin/false failed validation and no private fallback could be created; refusing a Homebrew run that could prompt invisibly."
      return 1
    }
    askpass_program="$REPLY"
    local -x SUDO_ASKPASS="$askpass_program"
    [[ "$askpass_program" == /usr/bin/false ]] || _sys_verbose_dim \
      "Homebrew's askpass is a private script that always fails; /usr/bin/false did not pass validation."
  fi
  {
    _sys_brew_update_phases "$brew_program" "$brew_fingerprint"
  } always {
    _sys_brew_askpass_release "$askpass_program" \
      || _sys_warn "Could not remove the private askpass script: $askpass_program"
  }
}

# The refresh, upgrade, autoremove, and cleanup phases of update-brew, run
# with the policy update-brew exported. Usage: _sys_brew_update_phases <brew>
_sys_brew_update_phases() {
  local brew_program="${1:-}" brew_fingerprint="${2:-}" REPLY
  [[ "$brew_program" == /* ]] || return 2
  if [[ -n "$brew_fingerprint" ]]; then
    _sys_update_program_revalidate brew "$brew_program" "$brew_fingerprint" || {
      _sys_update_owner_failure "$?" "The reviewed Homebrew executable changed; refusing refresh."
      return $?
    }
  fi
  _sys_info "Fetching latest formulae..."
  _sys_verbose_dim \
    "The metadata refresh is bounded to 120s with Homebrew curl retries disabled."
  _sys_verbose_dim \
    "Homebrew exposes no supported zero-wait control for its internal download locks; ZDX will not kill an active package mutation."
  # The refresh is a download, not a package mutation, so it may be bounded.
  # The absolute executable prevents a caller-defined shell function from
  # intercepting the timeout fallback or dropping the non-interactive policy.
  local -i refresh_rc=0
  _sys_run_with_timeout 120 \
    "$brew_program" update </dev/null >&2 || refresh_rc=$?
  if (( refresh_rc == 124 )); then
    _sys_error "Homebrew metadata refresh timed out after 120s."
    return 1
  elif (( refresh_rc != 0 )); then
    _sys_error "Homebrew update failed."
    (( refresh_rc == 130 || refresh_rc == 143 )) && return $refresh_rc
    return 1
  fi

  # Mutating phases run to their reported result. HOMEBREW_NO_AUTO_UPDATE
  # prevents each phase from starting a second, unbounded metadata fetch.
  local -x HOMEBREW_NO_AUTO_UPDATE=1
  # The list is a plan for the result only; a failed probe never blocks the
  # upgrade and leaves the outcome without a change count. An interrupted
  # probe is not a failed one: it stops before the upgrade.
  local outdated_output=""
  local -a outdated_names=()
  local -i outdated_known=0 outdated_rc=0
  outdated_output=$(
    _sys_run_bounded_probe 60 262144 "$brew_program" outdated --quiet \
      </dev/null 2>/dev/null
  ) || outdated_rc=$?
  if (( outdated_rc == 130 || outdated_rc == 143 )); then
    _sys_error \
      "Homebrew outdated check interrupted (status $outdated_rc); no upgrade was started."
    return $outdated_rc
  elif (( outdated_rc == 0 )); then
    outdated_known=1
    outdated_names=("${(@f)outdated_output}")
    outdated_names=("${(@)outdated_names:#}")
  fi
  # An outdated package is a plan, not a change: the installed versions are
  # compared across the upgrade. Unreadable versions leave a neutral result.
  local versions_before="" versions_after=""
  local -i versions_known=0 versions_rc=0
  if (( ${#outdated_names} > 0 )); then
    versions_before=$(_sys_brew_installed_versions "$brew_program") \
      || versions_rc=$?
    if (( versions_rc == 130 || versions_rc == 143 )); then
      _sys_error \
        "Homebrew version check interrupted (status $versions_rc); no upgrade was started."
      return $versions_rc
    fi
    (( versions_rc == 0 )) && versions_known=1
  fi
  _sys_info "Upgrading packages..."
  if [[ -n "$brew_fingerprint" ]]; then
    _sys_update_program_revalidate brew "$brew_program" "$brew_fingerprint" || {
      _sys_update_owner_failure "$?" "The reviewed Homebrew executable changed; refusing upgrade."
      return $?
    }
  fi
  if "$brew_program" upgrade --no-ask </dev/null >&2; then
    :
  else
    local -i mutation_rc=$?
    _sys_error "Homebrew upgrade failed."
    (( mutation_rc == 130 || mutation_rc == 143 )) && return $mutation_rc
    return 1
  fi
  # Read before autoremove and cleanup, which remove versions without
  # upgrading anything.
  if (( versions_known )); then
    versions_rc=0
    versions_after=$(_sys_brew_installed_versions "$brew_program") \
      || versions_rc=$?
    if (( versions_rc == 130 || versions_rc == 143 )); then
      _sys_error \
        "Homebrew upgrade finished, but its version check was interrupted (status $versions_rc)."
      return $versions_rc
    fi
    (( versions_rc == 0 )) || versions_known=0
  fi

  _sys_info "Removing unused dependencies..."
  if [[ -n "$brew_fingerprint" ]]; then
    _sys_update_program_revalidate brew "$brew_program" "$brew_fingerprint" || {
      _sys_update_owner_failure "$?" "The reviewed Homebrew executable changed; refusing autoremove."
      return $?
    }
  fi
  if "$brew_program" autoremove </dev/null >&2; then
    :
  else
    local -i mutation_rc=$?
    _sys_error "Homebrew autoremove failed."
    (( mutation_rc == 130 || mutation_rc == 143 )) && return $mutation_rc
    return 1
  fi

  _sys_info "Cleaning up old versions..."
  if [[ -n "$brew_fingerprint" ]]; then
    _sys_update_program_revalidate brew "$brew_program" "$brew_fingerprint" || {
      _sys_update_owner_failure "$?" "The reviewed Homebrew executable changed; refusing cleanup."
      return $?
    }
  fi
  if "$brew_program" cleanup </dev/null >&2; then
    :
  else
    local -i mutation_rc=$?
    _sys_error "Homebrew cleanup failed."
    (( mutation_rc == 130 || mutation_rc == 143 )) && return $mutation_rc
    return 1
  fi

  # A package was upgraded when the upgrade left it with an installed version
  # that it did not have before; a version that only disappeared was cleaned
  # up. "Nothing changed" is a claim about every outdated package, so it needs
  # each of them in two equal inventories; an outdated tap formula is listed
  # by its full name and installed under its short one.
  local -a upgraded_names=()
  local -i versions_cover_plan=1 versions_equal=1
  if (( versions_known )); then
    local -A installed_before=() installed_after=()
    local version_record package_name package_version
    for version_record in "${(@f)versions_before}"; do
      [[ -n "$version_record" ]] || continue
      installed_before[${version_record%%$'\t'*}]="${version_record#*$'\t'}"
    done
    for version_record in "${(@f)versions_after}"; do
      [[ -n "$version_record" ]] || continue
      package_name="${version_record%%$'\t'*}"
      installed_after[$package_name]="${version_record#*$'\t'}"
      if (( ! ${+installed_before[$package_name]} )); then
        versions_equal=0
        continue
      fi
      [[ "${installed_before[$package_name]}" == "${installed_after[$package_name]}" ]] \
        && continue
      versions_equal=0
      for package_version in ${(s: :)installed_after[$package_name]}; do
        [[ " ${installed_before[$package_name]} " == *" $package_version "* ]] \
          && continue
        upgraded_names+=("$package_name")
        break
      done
    done
    (( ${#installed_before} == ${#installed_after} )) || versions_equal=0
    for package_name in "${outdated_names[@]}"; do
      package_name="${package_name:t}"
      (( ${+installed_before[$package_name]} \
        && ${+installed_after[$package_name]} )) || versions_cover_plan=0
    done
  fi

  local upgraded_count_label=""
  if (( ! outdated_known )); then
    _sys_report_result done "upgrade, autoremove, and cleanup completed" \
      "Homebrew update completed."
  elif (( ${#outdated_names} == 0 )); then
    _sys_report_result current "no outdated formulae or casks" \
      "Homebrew is up to date; no outdated formulae or casks were found."
  elif (( ${#upgraded_names} > 0 )); then
    _sys_count_noun "${#upgraded_names}" package
    upgraded_count_label="$REPLY"
    local upgraded_preview="${(j:, :)upgraded_names[1,5]}"
    (( ${#upgraded_names} > 5 )) && upgraded_preview+=", …"
    _sys_report_result updated "$upgraded_count_label upgraded ($upgraded_preview)" \
      "Homebrew updated: $upgraded_count_label upgraded ($upgraded_preview)."
  elif (( versions_known && versions_cover_plan && versions_equal )); then
    _sys_report_result current "no installed version changed" \
      "Homebrew upgrade completed; no installed version changed."
  else
    _sys_report_result done "upgrade, autoremove, and cleanup completed" \
      "Homebrew update completed."
  fi
}

# Prints "name<TAB>versions" for every installed formula and cask: the
# before-and-after change evidence of update-brew. Returns the probe's status,
# so an interruption stays 130 or 143.
# Usage: _sys_brew_installed_versions <brew>
_sys_brew_installed_versions() {
  emulate -L zsh
  local brew_program="${1:-}" output="" line MATCH MBEGIN MEND
  local -a match=() mbegin=() mend=()
  local -A observed=()
  local -i probe_rc=0
  [[ "$brew_program" == /* ]] || return 2
  output=$(_sys_run_bounded_probe 60 262144 "$brew_program" list --versions \
    </dev/null 2>/dev/null) || probe_rc=$?
  (( probe_rc == 0 )) || return "$probe_rc"
  for line in "${(@f)output}"; do
    [[ -n "$line" ]] || continue
    # The name is ASCII; the control characters of the version are checked in
    # the caller's locale, which also knows the C1 range.
    () {
      local LC_ALL=C
      [[ "$line" =~ '^([A-Za-z0-9][A-Za-z0-9@+._-]*) ([^[:cntrl:]]+)$' ]]
    } && [[ "${match[2]}" != *[[:cntrl:]]* ]] || return 1
    # A formula and a cask may have the same name. Their listing order
    # cannot identify which package owns each version.
    (( ${+observed[${match[1]}]} )) && return 1
    observed[${match[1]}]=1
    print -r -- "${match[1]}"$'\t'"${match[2]}"
  done
}

# The actual logged callback: one bounded Snap read, stdout data kept private.
# The outer, independently timed head prevents stderr from escaping its cap.
_sys_snap_refresh_capture() {
  emulate -L zsh
  local capture="$1" snap_program="$2" head_program="$3" result=""
  local -a identities=("$4" "$5" "$6")
  local -i max_bytes=262144 observed=0 status_bytes=0 index=0
  local -a capture_status=()
  local -A state=()
  {
    local -i probe_rc=0
    LC_ALL=C _sys_run_bounded_probe 30 "$max_bytes" \
      "$snap_program" refresh --list < /dev/null > "$capture/data" || probe_rc=$?
    print -r -- "$probe_rc" > "$capture/status"
  } 2>&1 | _sys_run_with_timeout 30 "$head_program" -c "$(( max_bytes + 1 ))" \
    > "$capture/errors"
  capture_status=("${pipestatus[@]}")
  (( ${#capture_status} == 2 )) || return 1
  # An interrupt wins over a concurrent reader deadline. Neither permits data
  # consumption; a validated producer stop also survives diagnostic overflow.
  local code
  local -i failure_rc=1
  for code in "${capture_status[@]}"; do
    (( code == 130 || code == 143 )) && return "$code"
    (( code == 124 )) && failure_rc=124
  done
  local entry
  for entry in status data errors; do
    case "$entry" in status) index=3 ;; data) index=1 ;; errors) index=2 ;; esac
    [[ -f "$capture/$entry" && ! -L "$capture/$entry" ]] \
      && zstat -LH state -- "$capture/$entry" 2>/dev/null || return "$failure_rc"
    (( state[uid] == EUID && state[nlink] == 1 \
      && (state[mode] & 8#777) == 8#600 )) || return "$failure_rc"
    [[ "${state[device]}:${state[inode]}" == "${identities[index]}" ]] \
      || return "$failure_rc"
    if [[ "$entry" == status ]]; then
      (( state[size] > 0 && state[size] <= 4 )) || return "$failure_rc"
      status_bytes="${state[size]}"
      result=$(command cat "$capture/status") || return "$failure_rc"
      [[ "$result" == <-> && ${#result} -le 3 ]] || return "$failure_rc"
      observed=$(( 10#$result ))
      (( observed <= 255 && status_bytes == ${#result} + 1 )) || return "$failure_rc"
      (( observed == 124 || observed == 130 || observed == 143 )) \
        && failure_rc="$observed"
      (( capture_status[1] == 0 && capture_status[2] == 0 )) \
        || return "$failure_rc"
    elif (( state[size] > max_bytes )); then
      _sys_error "Snap refresh discovery output exceeded its byte limit."
      return "$failure_rc"
    fi
  done
  # The normal logged-command service owns replay, escaping and redaction.
  command cat "$capture/errors" >&2 || return "$failure_rc"
  return "$observed"
}

# Publish stdout only after the actual logged callback has succeeded.
# Usage: _sys_snap_refresh_plan <snap>
_sys_snap_refresh_plan() {
  emulate -L zsh
  local snap_program="${1:-}"
  local REPLY="" parent="" capture="" identity="" head_program=""
  local -i operation_rc=1
  local -A state=()
  local -a identities=()
  [[ "$snap_program" == /* ]] || return 2
  _sys_tool_program head || return 1
  head_program="$REPLY"
  _sys_temp_parent_safe "${TMPDIR:-/tmp}" || return 1
  parent="${REPLY%/}"
  zmodload -F zsh/stat b:zstat 2>/dev/null || return 1
  capture=$(umask 077; command mktemp -d "$parent/zdx-snap-refresh.XXXXXX") \
    || return 1
  {
    [[ "${capture:h}" == "$parent" && "${capture:t}" == zdx-snap-refresh.?????? \
      && "$capture" == "${capture:A}" && -d "$capture" && ! -L "$capture" ]] \
      && zstat -LH state -- "$capture" 2>/dev/null || return 1
    (( state[uid] == EUID && (state[mode] & 8#777) == 8#700 )) || return 1
    identity="${state[device]}:${state[inode]}"
    local entry
    for entry in data errors status; do
      (umask 077; : > "$capture/$entry") || return 1
      [[ -f "$capture/$entry" && ! -L "$capture/$entry" ]] \
        && zstat -LH state -- "$capture/$entry" 2>/dev/null || return 1
      (( state[uid] == EUID && state[nlink] == 1 && state[size] == 0 \
        && (state[mode] & 8#777) == 8#600 )) || return 1
      identities+=("${state[device]}:${state[inode]}")
    done
    _sys_run_logged "snap refresh --list" \
      _sys_snap_refresh_capture "$capture" "$snap_program" "$head_program" \
      "${identities[@]}" || return $?
    [[ -d "$capture" && ! -L "$capture" ]] \
      && zstat -LH state -- "$capture" 2>/dev/null \
      && [[ "${state[device]}:${state[inode]}" == "$identity" ]] || return 1
    (( state[uid] == EUID && (state[mode] & 8#777) == 8#700 )) || return 1
    [[ -f "$capture/data" && ! -L "$capture/data" ]] \
      && zstat -LH state -- "$capture/data" 2>/dev/null \
      && [[ "${state[device]}:${state[inode]}" == "${identities[1]}" ]] || return 1
    (( state[uid] == EUID && state[nlink] == 1 && state[size] <= 262144 \
      && (state[mode] & 8#777) == 8#600 )) || return 1
    command cat "$capture/data"
  } always {
    operation_rc=$?
    if [[ -n "$identity" && -d "$capture" && ! -L "$capture" ]] \
      && zstat -LH state -- "$capture" 2>/dev/null \
      && [[ "${state[device]}:${state[inode]}" == "$identity" ]]; then
      command rm -rf -- "$capture"
    fi
  }
  return "$operation_rc"
}

update-snap() {
  emulate -L zsh
  setopt EXTENDED_GLOB
  local REPLY
  local -a reply=()
  _sys_update_parse_plan_flags update-snap "$@" || return $?
  [[ "$REPLY" == "help" ]] && return 0
  local -i dry_run="${reply[1]}" assume_yes="${reply[2]}"
  if ! builtin whence -p -- snap &>/dev/null; then
    _sys_report_not_applicable update-snap "Snap is not installed"
    return
  fi
  if ! _sys_snap_ready; then
    _sys_report_not_applicable update-snap "snapd is not running"
    return
  fi
  # Review and refresh use this one path, and the refresh runs it as root.
  _sys_update_resolve_trusted_program snap || {
    _sys_error "The active snap executable is not a trusted root-owned program."
    _sys_report_result blocked "untrusted snap executable"
    return 1
  }
  local snap_program="$REPLY" snap_label=""
  snap_label=$(_sys_display_escape "$snap_program")
  _sys_header "Snap Update Scope"

  local refresh_plan=""
  local -i refresh_plan_rc=0
  refresh_plan=$(_sys_snap_refresh_plan "$snap_program") || refresh_plan_rc=$?
  if (( refresh_plan_rc == 124 )); then
    _sys_error "Snap refresh discovery timed out after 30s."
    return 1
  elif (( refresh_plan_rc == 130 || refresh_plan_rc == 143 )); then
    _sys_error "Snap refresh discovery interrupted (status $refresh_plan_rc)."
    return "$refresh_plan_rc"
  elif (( refresh_plan_rc != 0 )); then
    _sys_error "Snap could not calculate the refresh plan."
    return 1
  fi
  if [[ -z "${refresh_plan//[[:space:]]/}" \
    || "$refresh_plan" == "All snaps up to date." ]]; then
    _sys_report_result current "no refreshes pending" \
      "No Snap refreshes are currently pending."
    return 0
  fi
  local plan_line
  local -a pending_snaps=() fields=()
  local -i header_seen=0
  for plan_line in "${(@f)refresh_plan}"; do
    [[ -n "${plan_line//[[:space:]]/}" ]] || continue
    IFS=$' \t' read -rA fields <<< "$plan_line"
    if (( ! header_seen )); then
      (( ${#fields} >= 6 )) \
        && [[ "${fields[1]}" == Name && "${fields[2]}" == Version \
          && "${fields[3]}" == Rev ]] || {
        _sys_error "Snap returned an unrecognized refresh-plan header."
        return 1
      }
      header_seen=1
      continue
    fi
    (( ${#fields} >= 6 )) \
      && [[ "${fields[1]}" == [a-z0-9][a-z0-9-]#(|_[a-z0-9](#c1,10)) \
        && "${fields[3]}" == <-> ]] || {
      _sys_error "Snap returned an incomplete refresh-plan row."
      return 1
    }
    pending_snaps+=("${fields[1]}")
  done
  if (( ${#pending_snaps} == 0 )); then
    _sys_report_result current "no refreshes pending" \
      "No Snap refreshes are currently pending."
    return 0
  fi
  _sys_info "Currently pending Snap refreshes (advisory; snap resolves the final transaction):"
  for plan_line in "${(@f)refresh_plan}"; do
    _sys_dim "$plan_line"
  done
  local pending_label=""
  _sys_count_noun "${#pending_snaps}" snap
  pending_label="$REPLY"
  (( dry_run )) && {
    _sys_report_result planned "$pending_label pending" \
      "Dry run complete; Snap packages were not changed."
    return 0
  }
  if (( ! assume_yes )); then
    if [[ ! -t 0 || ! -t 2 ]]; then
      _sys_error "Non-interactive Snap updates require --yes."
      return 1
    fi
    _sys_confirm "Run the privileged dynamic Snap refresh scope?" || {
      local -i confirm_rc=$?
      case "$confirm_rc" in
        1) _sys_info "Cancelled."; return 0 ;;
        130|143) return "$confirm_rc" ;;
        *) return 1 ;;
      esac
    }
  fi

  local -a privilege_prefix=()
  _sys_privilege_authorize "$snap_label refresh" || return $?
  privilege_prefix=("${reply[@]}")
  _sys_snap_ready || {
    _sys_error "snapd changed during authentication; no refresh was started."
    return 1
  }
  local privilege_label=""
  (( ${#privilege_prefix[@]} > 0 )) \
    && privilege_label="${(j: :)privilege_prefix} "
  # A pending refresh is a plan, not a change: the active revisions are
  # compared across the refresh. Unreadable revisions leave a neutral result.
  local revisions_before="" revisions_after=""
  local -i revisions_known=0 revisions_rc=0
  revisions_before=$(_sys_snap_active_revisions "$snap_program") \
    || revisions_rc=$?
  if (( revisions_rc == 130 || revisions_rc == 143 )); then
    _sys_error \
      "Snap revision check interrupted (status $revisions_rc); no refresh was started."
    return $revisions_rc
  fi
  (( revisions_rc == 0 )) && revisions_known=1
  _sys_info "Privileged operation: ${privilege_label}$snap_label refresh"
  local -i refresh_rc=0
  command "${privilege_prefix[@]}" "$snap_program" refresh </dev/null >&2 \
    || refresh_rc=$?
  if (( refresh_rc != 0 )); then
    _sys_error "Snap refresh failed."
    (( refresh_rc == 130 || refresh_rc == 143 )) && return $refresh_rc
    return 1
  fi
  if (( revisions_known )); then
    revisions_rc=0
    revisions_after=$(_sys_snap_active_revisions "$snap_program") \
      || revisions_rc=$?
    if (( revisions_rc == 130 || revisions_rc == 143 )); then
      _sys_error \
        "Snap refresh finished, but its revision check was interrupted (status $revisions_rc)."
      return $revisions_rc
    fi
    (( revisions_rc == 0 )) || revisions_known=0
  fi

  # A snap was refreshed when its active revision differs across the refresh.
  # "Nothing changed" is a claim about every pending snap, so it needs each of
  # them in two equal inventories of active revisions.
  local -a refreshed_snaps=()
  local -i revisions_cover_plan=1 revisions_equal=1
  if (( revisions_known )); then
    local -A active_before=() active_after=()
    local revision_record snap_name
    for revision_record in "${(@f)revisions_before}"; do
      [[ -n "$revision_record" ]] || continue
      active_before[${revision_record%%$'\t'*}]="${revision_record#*$'\t'}"
    done
    for revision_record in "${(@f)revisions_after}"; do
      [[ -n "$revision_record" ]] || continue
      snap_name="${revision_record%%$'\t'*}"
      active_after[$snap_name]="${revision_record#*$'\t'}"
      if (( ! ${+active_before[$snap_name]} )); then
        revisions_equal=0
        continue
      fi
      [[ "${active_before[$snap_name]}" == "${active_after[$snap_name]}" ]] \
        || refreshed_snaps+=("$snap_name")
    done
    (( ${#active_before} == ${#active_after} )) || revisions_equal=0
    for snap_name in "${pending_snaps[@]}"; do
      (( ${+active_before[$snap_name]} && ${+active_after[$snap_name]} )) \
        || revisions_cover_plan=0
    done
  fi
  if (( ${#refreshed_snaps} > 0 )); then
    _sys_count_noun "${#refreshed_snaps}" snap
    local refreshed_label="$REPLY"
    local refreshed_preview="${(j:, :)refreshed_snaps[1,5]}"
    (( ${#refreshed_snaps} > 5 )) && refreshed_preview+=", …"
    _sys_report_result updated \
      "$refreshed_label refreshed ($refreshed_preview)" \
      "Snap packages refreshed: $refreshed_label ($refreshed_preview)."
  elif (( revisions_known && revisions_cover_plan && revisions_equal )); then
    _sys_report_result current "no active revision changed" \
      "Snap refresh completed; no active revision changed."
  else
    _sys_report_result done "refresh completed" "Snap refresh completed."
  fi
}

# Prints "name<TAB>revision" for the active revision of every installed snap:
# the before-and-after change evidence of update-snap. An unrecognized
# inventory returns 1; otherwise the probe's status is returned, so an
# interruption stays 130 or 143.
# Usage: _sys_snap_active_revisions <snap>
_sys_snap_active_revisions() {
  emulate -L zsh
  setopt EXTENDED_GLOB
  local snap_program="${1:-}" output="" line IFS=$' \t\n'
  local -a fields=()
  local -A observed=()
  local -i probe_rc=0 columns=0
  [[ "$snap_program" == /* ]] || return 2
  output=$(LC_ALL=C _sys_run_bounded_probe 20 262144 \
    "$snap_program" list --all </dev/null 2>/dev/null) || probe_rc=$?
  (( probe_rc == 0 )) || return "$probe_rc"
  for line in "${(@f)output}"; do
    fields=(${=line})
    (( ${#fields} > 0 )) || continue
    if (( columns == 0 )); then
      (( ${#fields} >= 5 )) \
        && [[ "${fields[1]}" == Name && "${fields[2]}" == Version \
          && "${fields[3]}" == Rev && "${fields[-1]}" == Notes ]] || return 1
      columns=${#fields}
      continue
    fi
    (( ${#fields} == columns )) || return 1
    # Only the Notes column marks a revision as disabled, and a local revision
    # such as x1 is not a store revision.
    [[ ",${fields[-1]}," != *,disabled,* \
      && "${fields[1]}" == [a-z0-9][a-z0-9-]#(|_[a-z0-9](#c1,10)) \
      && "${fields[3]}" == <-> ]] || continue
    (( ${+observed[${fields[1]}]} )) && return 1
    observed[${fields[1]}]=1
    print -r -- "${fields[1]}"$'\t'"${fields[3]}"
  done
  (( columns > 0 ))
}

# Compatibility name kept local to the DNF helpers and their focused tests.
_sys_dnf_resolve_trusted_program() {
  _sys_update_resolve_trusted_program "$@"
}

_sys_dnf_major_version() {
  emulate -L zsh
  local MATCH MBEGIN MEND
  local -a mbegin=() mend=()
  local dnf_program="${1:-}"
  [[ "$dnf_program" == /* && "$dnf_program" != *[[:cntrl:]]* ]] \
    || return 2
  local PATH=/usr/sbin:/usr/bin:/sbin:/bin
  _sys_dnf_resolve_trusted_program env || {
    _sys_error "A trusted root-owned env program is required for DNF probes."
    return 1
  }
  local env_program="$REPLY"
  local -a clean_environment=(
    -i
    HOME=/nonexistent
    XDG_CACHE_HOME=/nonexistent
    XDG_CONFIG_HOME=/nonexistent
    XDG_DATA_HOME=/nonexistent
    LC_ALL=C
    PATH=/usr/sbin:/usr/bin:/sbin:/bin
    TERM=dumb
    DNF5_FORCE_INTERACTIVE=0
    PYTHONNOUSERSITE=1
  )
  local version_output
  version_output=$(
    _sys_run_bounded_probe 10 16384 \
      "$env_program" "${clean_environment[@]}" \
      "$dnf_program" --version </dev/null 2>/dev/null
  ) || {
    _sys_update_owner_failure "$?" "DNF did not return a bounded version record."
    return $?
  }
  local first_line="${version_output%%$'\n'*}"
  local -a match=()
  reply=()
  if [[ "$first_line" \
    =~ '^dnf5 version (5)\.([0-9]+)\.([0-9]+)\.([0-9]+)$' ]]; then
    REPLY=5
    reply=("${match[@]}")
  elif [[ "$first_line" =~ '^(4)\.([0-9]+)\.([0-9]+)$' ]]; then
    REPLY=4
    reply=("${match[@]}")
  else
    _sys_error "DNF returned an unsupported version record."
    return 1
  fi
}

_sys_dnf5_persistdir() {
  local dnf_program="${1:-}"
  [[ "$dnf_program" == /* && "$dnf_program" != *[[:cntrl:]]* ]] \
    || return 2
  local PATH=/usr/sbin:/usr/bin:/sbin:/bin
  _sys_dnf_resolve_trusted_program env || {
    _sys_error "A trusted root-owned env program is required for DNF5 probes."
    return 1
  }
  local env_program="$REPLY"
  local -a clean_environment=(
    -i
    HOME=/nonexistent
    XDG_CACHE_HOME=/nonexistent
    XDG_CONFIG_HOME=/nonexistent
    XDG_DATA_HOME=/nonexistent
    LC_ALL=C
    PATH=/usr/sbin:/usr/bin:/sbin:/bin
    TERM=dumb
    DNF5_FORCE_INTERACTIVE=0
    PYTHONNOUSERSITE=1
  )
  local config_output
  config_output=$(
    _sys_run_bounded_probe 10 262144 \
      "$env_program" "${clean_environment[@]}" \
      "$dnf_program" --dump-main-config </dev/null 2>/dev/null
  ) || {
    _sys_update_owner_failure "$?" "DNF5 did not return a bounded main configuration."
    return $?
  }

  local persistdir="" installroot="" skip_system_repo_lock="" config_line
  local -i persistdir_records=0 installroot_records=0 skip_lock_records=0
  for config_line in "${(@f)config_output}"; do
    case "$config_line" in
      'persistdir = '*)
        (( ++persistdir_records ))
        persistdir="${config_line#persistdir = }"
        ;;
      'installroot = '*)
        (( ++installroot_records ))
        installroot="${config_line#installroot = }"
        ;;
      'skip_system_repo_lock = '*)
        (( ++skip_lock_records ))
        skip_system_repo_lock="${config_line#skip_system_repo_lock = }"
        ;;
    esac
  done
  (( persistdir_records == 1 && installroot_records == 1 \
    && skip_lock_records <= 1 )) \
    && [[ "$installroot" == "/" \
      && "$persistdir" == /* \
      && "$persistdir" != "/" \
      && "$persistdir" != *[[:cntrl:]]* \
      && ${#persistdir} -le 4096 \
      && "${persistdir:a}" == "$persistdir" \
      && ( "$skip_lock_records" == 0 \
        || "$skip_system_repo_lock" == "True" \
        || "$skip_system_repo_lock" == "False" \
        || "$skip_system_repo_lock" == "true" \
        || "$skip_system_repo_lock" == "false" \
        || "$skip_system_repo_lock" == 0 \
        || "$skip_system_repo_lock" == 1 ) ]] || {
    _sys_error \
      "DNF5's effective system-root and persistdir could not be frozen safely."
    return 1
  }
  reply=("$persistdir" "$(( skip_lock_records == 1 ))")
  REPLY="$persistdir"
}

# Run DNF5 inside one trusted root Zsh wrapper. A trusted env(1) starts DNF with
# a fixed empty environment; proxy policy must therefore come from root-owned
# DNF configuration rather than caller-controlled variables. No environment
# data crosses the privilege boundary in argv or survives into DNF.
#
# DNF5 5.4 and newer waits on its system-repository lock. In guarded mode the
# wrapper takes the same whole-file fcntl write lock once, holds it while DNF5
# runs with only that redundant lock disabled, and leaves DNF5's separate
# transaction lock enabled. No active mutation is timed out.
_sys_dnf5_run_sanitized() {
  local lock_mode="${1:-}"
  local privilege_label="${2:-}"
  local dnf_program="${3:-}"
  local persistdir="${4:-}"
  shift 4 2>/dev/null || return 2
  local -a privilege_prefix=("$@")
  [[ "$lock_mode" == 0 || "$lock_mode" == 1 ]] || return 2
  [[ "$dnf_program" == /* && "$dnf_program" != *[[:cntrl:]]* ]] \
    || return 2
  if (( lock_mode )) \
    || [[ -n "$persistdir" ]]; then
    [[ "$persistdir" == /* && "$persistdir" != "/" \
      && "$persistdir" != *[[:cntrl:]]* \
      && "${persistdir:a}" == "$persistdir" ]] || return 2
  fi

  local PATH=/usr/sbin:/usr/bin:/sbin:/bin
  local REPLY
  _sys_dnf_resolve_trusted_program zsh || {
    _sys_error "A trusted root-owned Zsh is required for the DNF5 runner."
    return 1
  }
  local zsh_program="$REPLY"
  _sys_dnf_resolve_trusted_program env || {
    _sys_error "A trusted root-owned env program is required for DNF5."
    return 1
  }
  local env_program="$REPLY"
  local -a fixed_environment=(
    HOME=/nonexistent
    XDG_CACHE_HOME=/nonexistent
    XDG_CONFIG_HOME=/nonexistent
    XDG_DATA_HOME=/nonexistent
    LC_ALL=C
    PATH=/usr/sbin:/usr/bin:/sbin:/bin
    TERM=dumb
    DNF5_FORCE_INTERACTIVE=0
    PYTHONNOUSERSITE=1
  )
  local lock_path=""
  (( lock_mode )) && lock_path="${persistdir%/}/system-repo.lock"
  local wrapper_source='
setopt LOCAL_OPTIONS NO_UNSET
zmodload -F zsh/stat b:zstat 2>/dev/null || exit 70
local lock_mode="$1" lock_path="$2" persistdir="$3" dnf_program="$4"
local env_program="$5"
[[ "$lock_mode" == 0 || "$lock_mode" == 1 ]] || exit 70
[[ "$dnf_program" == /* && "$dnf_program" != *[[:cntrl:]]* \
  && "$env_program" == /* && "$env_program" != *[[:cntrl:]]* ]] || exit 70
if (( lock_mode )) || [[ -n "$persistdir" ]]; then
  [[ "$persistdir" == /* && "$persistdir" != "/" \
    && "$persistdir" != *[[:cntrl:]]* \
    && "${persistdir:a}" == "$persistdir" ]] || exit 70
fi
if (( lock_mode )); then
  [[ "$lock_path" == "${persistdir%/}/system-repo.lock" ]] || exit 70
else
  [[ -z "$lock_path" ]] || exit 70
fi

local -A path_state=() program_state=()
local trusted_directory path_cursor path_component
local -a trusted_directories=("${dnf_program:h}" "${env_program:h}")
[[ -n "$persistdir" ]] && trusted_directories=("$persistdir" "${trusted_directories[@]}")
for trusted_directory in "${trusted_directories[@]}"; do
  path_cursor=""
  for path_component in "${(@s:/:)trusted_directory}"; do
    [[ -n "$path_component" ]] || continue
    path_cursor+="/$path_component"
    [[ -d "$path_cursor" && ! -L "$path_cursor" ]] \
      && zstat -H path_state "$path_cursor" 2>/dev/null || exit 70
    (( path_state[uid] == 0 && (path_state[mode] & 8#22) == 0 )) || exit 70
  done
done
[[ -f "$dnf_program" && ! -L "$dnf_program" && -x "$dnf_program" ]] \
  && zstat -H program_state "$dnf_program" 2>/dev/null || exit 70
(( program_state[uid] == 0 && (program_state[mode] & 8#22) == 0 )) || exit 70
[[ -f "$env_program" && ! -L "$env_program" && -x "$env_program" ]] \
  && zstat -H program_state "$env_program" 2>/dev/null || exit 70
(( program_state[uid] == 0 && (program_state[mode] & 8#22) == 0 )) || exit 70

local -a dnf_arguments=(
  --installroot=/
)
[[ -n "$persistdir" ]] \
  && dnf_arguments+=("--setopt=persistdir=$persistdir")
local -i lock_fd=-1 lock_rc=0 dnf_rc=0
if (( lock_mode )); then
  zmodload zsh/system 2>/dev/null || exit 70
  if [[ ! -e "$lock_path" && ! -L "$lock_path" ]]; then
    local -i create_fd=-1
    local previous_umask
    previous_umask=$(umask) || exit 70
    umask 0022
    sysopen -w -m 0664 -o create,excl,nofollow,cloexec \
      -u create_fd -- "$lock_path" 2>/dev/null
    local -i create_rc=$?
    umask "$previous_umask" || exit 70
    if (( create_rc != 0 )); then
      [[ -e "$lock_path" || -L "$lock_path" ]] || exit 70
    fi
    (( create_fd >= 0 )) && exec {create_fd}>&-
  fi
  local -A lock_state=()
  [[ -f "$lock_path" && ! -L "$lock_path" ]] \
    && zstat -H lock_state "$lock_path" 2>/dev/null || exit 70
  (( lock_state[uid] == 0 && lock_state[nlink] == 1 \
    && (lock_state[mode] & 8#2) == 0 )) || exit 70
  zsystem flock -t 0 -f lock_fd "$lock_path" 2>/dev/null \
    || lock_rc=$?
  if (( lock_rc != 0 )); then
    print -u2 -r -- \
      "DNF5 system repository is busy; strict no-wait policy aborted this step."
    exit 75
  fi
  dnf_arguments+=(--setopt=skip_system_repo_lock=True)
fi
dnf_arguments+=(--assumeyes --refresh upgrade)

if (( lock_mode )); then
  {
    "$env_program" -i HOME=/nonexistent XDG_CACHE_HOME=/nonexistent \
      XDG_CONFIG_HOME=/nonexistent XDG_DATA_HOME=/nonexistent LC_ALL=C \
      PATH=/usr/sbin:/usr/bin:/sbin:/bin TERM=dumb \
      DNF5_FORCE_INTERACTIVE=0 PYTHONNOUSERSITE=1 \
      "$dnf_program" "${dnf_arguments[@]}" </dev/null
    dnf_rc=$?
  } always {
    zsystem flock -u "$lock_fd" 2>/dev/null || true
  }
else
  "$env_program" -i HOME=/nonexistent XDG_CACHE_HOME=/nonexistent \
    XDG_CONFIG_HOME=/nonexistent XDG_DATA_HOME=/nonexistent LC_ALL=C \
    PATH=/usr/sbin:/usr/bin:/sbin:/bin TERM=dumb \
    DNF5_FORCE_INTERACTIVE=0 PYTHONNOUSERSITE=1 \
    "$dnf_program" "${dnf_arguments[@]}" </dev/null
  dnf_rc=$?
fi
exit $dnf_rc
'

  local wrapper_label="sanitized runner"
  (( lock_mode )) && wrapper_label="no-wait lock guard"
  _sys_info \
    "Privileged operation: ${privilege_label}$(_sys_display_escape "$env_program") -i <fixed-system-environment> $(_sys_display_escape "$zsh_program") -fc <fixed DNF5 $wrapper_label> zdx-dnf5-runner $lock_mode $(_sys_display_escape "$lock_path") $(_sys_display_escape "$persistdir") $(_sys_display_escape "$dnf_program") $(_sys_display_escape "$env_program")"
  local skip_lock_label=""
  local persistdir_label=""
  [[ -n "$persistdir" ]] \
    && persistdir_label=" --setopt=persistdir=$(_sys_display_escape "$persistdir")"
  (( lock_mode )) \
    && skip_lock_label=" --setopt=skip_system_repo_lock=True"
  _sys_dim \
    "Sanitized command: env -i <fixed-system-environment> $(_sys_display_escape "$dnf_program") --installroot=/${persistdir_label}${skip_lock_label} --assumeyes --refresh upgrade"
  command "${privilege_prefix[@]}" "$env_program" -i \
    "${fixed_environment[@]}" \
    "$zsh_program" -fc "$wrapper_source" \
    zdx-dnf5-runner \
    "$lock_mode" "$lock_path" "$persistdir" "$dnf_program" \
    "$env_program" >&2
}

_sys_dnf5_run_without_system_lock() {
  _sys_dnf5_run_sanitized 0 "$@"
}

_sys_dnf5_run_guarded() {
  _sys_dnf5_run_sanitized 1 "$@"
}

_sys_update_render_platform_plan() {
  local plan_output="$1" REPLY
  local -a plan_lines=()
  [[ -n "$plan_output" ]] && plan_lines=("${(@f)plan_output}")
  if (( ${#plan_lines[@]} == 0 )); then
    _sys_info "The package manager reported no pending package records."
    return 0
  fi

  _sys_info "Current package-manager plan:"
  local plan_line
  local -i displayed=0 total_lines=0
  for plan_line in "${plan_lines[@]}"; do
    [[ -n "$plan_line" ]] && (( ++total_lines ))
  done
  for plan_line in "${plan_lines[@]}"; do
    [[ -n "$plan_line" ]] || continue
    _sys_dim "$plan_line"
    (( ++displayed >= 50 )) && break
  done
  (( total_lines > displayed )) \
    && _sys_count_noun "$(( total_lines - displayed ))" line \
    && _sys_dim "... and $REPLY more"
}

# The macOS native step. ZDX installs only the listed updates that need no
# restart, by exact label and without a second scan. An update that needs a
# restart, and every macOS update or upgrade, is left to the user: it needs a
# restart and, on Apple silicon, the credentials of a volume owner, which ZDX
# never passes. A pending restart is a normal state of a Mac, not a failure,
# so it is reported with a warning and a neutral outcome. Nothing listed is
# current and requests no privilege.
# Usage: _sys_update_softwareupdate <assume-yes> <dry-run> <program>
_sys_update_softwareupdate() {
  local assume_yes="${1:-0}" dry_run="${2:-0}" program="${3:-}"
  [[ "$program" == /* ]] || return 2
  local REPLY
  local -a reply=()
  _sys_info "Listing available macOS software updates..."
  local update_records=""
  local -i records_rc=0
  update_records=$(_sys_macos_softwareupdate_records "$program") \
    || records_rc=$?
  if (( records_rc == 124 )); then
    _sys_error "softwareupdate --list timed out after 120s."
    return 124
  elif (( records_rc != 0 )); then
    _sys_update_owner_failure "$records_rc" \
      "softwareupdate did not return a recognizable update list."
    return $?
  fi

  local record label kind title
  local -a install_labels=() restart_labels=() plan_rows=()
  local -i index=0
  for record in "${(@f)update_records}"; do
    [[ -n "$record" ]] || continue
    IFS=$'\t' read -r label kind title <<< "$record"
    (( ++index ))
    case "$kind" in
      install)
        install_labels+=("$label")
        plan_rows+=("$index"$'\t'"$label"$'\t'"install")
        ;;
      restart)
        restart_labels+=("$label")
        plan_rows+=("$index"$'\t'"$label"$'\t'"⊘ skipped (restart required)")
        ;;
      os)
        restart_labels+=("$label")
        plan_rows+=("$index"$'\t'"$label"$'\t'"⊘ skipped (macOS update)")
        ;;
      *)
        _sys_error "softwareupdate returned an unsupported update record."
        return 1
        ;;
    esac
  done
  if (( index == 0 )); then
    _sys_report_result current "no software updates available" \
      "No macOS software updates are available."
    return 0
  fi

  _sys_table $'#\tUpdate\tAction' "${plan_rows[@]}"
  local install_label="" restart_label="" restart_detail=""
  _sys_count_noun "${#install_labels}" update
  install_label="$REPLY"
  _sys_count_noun "${#restart_labels}" update
  restart_label="$REPLY"
  if (( ${#restart_labels} > 0 )); then
    local restart_preview="${(j:, :)restart_labels[1,5]}"
    if (( ${#restart_labels} > 5 )); then
      _sys_count_noun "$(( ${#restart_labels} - 5 ))" other
      restart_preview+=", and $REPLY"
    fi
    restart_detail="$restart_label left for a restart (System Settings)"
    _sys_warn \
      "Updates that need a restart were not installed: $restart_preview."
    _sys_dim \
      "Install them from System Settings > General > Software Update, or run sudo softwareupdate --install --restart <label> yourself."
    _sys_dim \
      "ZDX never restarts the Mac and never passes credentials to softwareupdate."
  fi
  if (( dry_run )); then
    _sys_report_result planned \
      "$install_label to install${restart_detail:+; $restart_detail}" \
      "Dry run complete; no software update was installed."
    return 0
  fi
  if (( ${#install_labels} == 0 )); then
    _sys_report_result skipped "$restart_detail" \
      "No macOS software update was installed; the listed updates need a restart."
    return 0
  fi

  if (( ! assume_yes )); then
    if [[ ! -t 0 || ! -t 2 ]]; then
      _sys_error "Non-interactive native package updates require --yes."
      return 1
    fi
    _sys_confirm "Install these exact macOS software updates?" || {
      local -i confirm_rc=$?
      case "$confirm_rc" in
        1) _sys_info "Native package update cancelled."; return 0 ;;
        130|143) return "$confirm_rc" ;;
        *) return 1 ;;
      esac
    }
  fi
  local -a privilege_prefix=()
  _sys_resolve_privilege_prefix || return 1
  privilege_prefix=("${reply[@]}")
  local privilege_label=""
  (( ${#privilege_prefix[@]} > 0 )) \
    && privilege_label="${(j: :)privilege_prefix} "
  _sys_info \
    "Privileged operation: ${privilege_label}$(_sys_display_escape "$program") --install --no-scan ${(j: :)${(@q-)install_labels}}"
  local -i install_rc=0
  command "${privilege_prefix[@]}" "$program" --install --no-scan \
    "${install_labels[@]}" </dev/null >&2 || install_rc=$?
  if (( install_rc != 0 )); then
    _sys_error "softwareupdate could not install the listed updates."
    _sys_report_result failed "softwareupdate --install failed (status $install_rc)"
    return "$install_rc"
  fi
  # Nothing reads the installed versions afterwards, so this is not "updated".
  local installed_preview="${(j:, :)install_labels[1,3]}"
  (( ${#install_labels} > 3 )) && installed_preview+=", …"
  _sys_report_result done \
    "$install_label installed ($installed_preview)${restart_detail:+; $restart_detail}" \
    "macOS software updates installed: $install_label ($installed_preview)."
}

# Private aggregate step for native package backends without a dedicated
# public update command. The caller has already selected update-system.
_sys_update_platform_packages() {
  local assume_yes="${1:-0}"
  local dry_run="${2:-0}"
  local -a reply=()
  local package_backend
  package_backend=$(_sys_capability_value package_manager) || return 1
  if _sys_has_capability "os-updates:softwareupdate"; then
    package_backend="softwareupdate"
  fi
  case "$package_backend" in
    dnf|pacman|zypper|apk|softwareupdate) ;;
    *) return 2 ;;
  esac
  if ! builtin whence -p -- "$package_backend" &>/dev/null; then
    _sys_error "The detected package backend is no longer available: $package_backend"
    return 1
  fi

  _sys_header "Native Package Update Scope"
  _sys_label "Backend:" "$package_backend"
  # Preview and mutation use this one path, and the mutation runs it as root.
  if [[ "$package_backend" == dnf ]]; then
    _sys_dnf_resolve_trusted_program dnf
  else
    _sys_update_resolve_trusted_program "$package_backend"
  fi || {
    _sys_error "The active $package_backend executable is not a trusted root-owned program."
    _sys_report_result blocked "untrusted $package_backend executable"
    return 1
  }
  local backend_program="$REPLY"
  if [[ "$package_backend" == softwareupdate ]]; then
    _sys_update_softwareupdate "$assume_yes" "$dry_run" "$backend_program"
    return
  fi
  _sys_warn "Any package records shown below are an advisory snapshot."
  _sys_dim "The final transaction is resolved after repository metadata refresh."
  local plan_output="" plan_rc=0
  local -i render_platform_plan=1
  local -i dnf5_minor=0 dnf5_lock_capable=0
  local dnf_major="" dnf5_persistdir=""
  case "$package_backend" in
    dnf)
      _sys_dnf_major_version "$backend_program" || return $?
      dnf_major="$REPLY"
      if [[ "$dnf_major" == 4 ]]; then
        _sys_warn \
          "DNF4 cannot represent zero download retries; retries=1 is its minimum finite policy."
        plan_output=$(
          _sys_run_bounded_probe --merge-stderr --any-status 60 4194304 \
            "$backend_program" --setopt=exit_on_lock=True \
              --setopt=retries=1 -q check-update </dev/null
        ) || plan_rc=$?
        (( plan_rc == 0 || plan_rc == 100 )) || {
          _sys_update_owner_failure "$plan_rc" "DNF4 could not calculate an update plan."
          return $?
        }
      else
        (( ${#reply[@]} == 4 )) \
          && [[ "${reply[1]}" == 5 && "${reply[2]}" == <-> ]] || {
          _sys_error "DNF5 returned an incomplete canonical version record."
          return 1
        }
        dnf5_minor="${reply[2]}"
        if (( dnf5_minor >= 2 )); then
          _sys_dnf5_persistdir "$backend_program" || return $?
          (( ${#reply[@]} == 2 )) \
            && [[ "${reply[1]}" == "$REPLY" \
              && ( "${reply[2]}" == 0 || "${reply[2]}" == 1 ) ]] || {
            _sys_error "DNF5 returned an inconsistent configuration record."
            return 1
          }
          dnf5_persistdir="${reply[1]}"
          dnf5_lock_capable="${reply[2]}"
        fi
        if (( dnf5_minor >= 4 && ! dnf5_lock_capable )); then
          _sys_error \
            "DNF5 5.4 or newer did not expose its required system-repository lock control."
          return 1
        fi
        render_platform_plan=0
        if (( dnf5_lock_capable )); then
          _sys_warn \
            "DNF5 candidate rendering is skipped because its read path can wait on the system-repository lock."
          _sys_dim \
            "Execution uses a held non-blocking lock guard; DNF5 still owns final dependency resolution."
        else
          if (( dnf5_minor < 2 )); then
            _sys_dim \
              "This early DNF5 path does not depend on config dumping and has no system-repository wait lock; its transaction lock remains non-blocking."
          else
            _sys_dim \
              "This pre-5.4 DNF5 has no system-repository wait lock; its transaction lock remains non-blocking."
          fi
        fi
      fi
      ;;
    pacman)
      plan_output=$(
        _sys_run_bounded_probe --merge-stderr --any-status 60 4194304 \
          "$backend_program" -Qu </dev/null
      ) || plan_rc=$?
      (( plan_rc == 0 || plan_rc == 1 )) || {
        _sys_update_owner_failure "$plan_rc" "Pacman could not calculate an update plan."
        return $?
      }
      ;;
    zypper)
      _sys_warn \
        "Zypper has no supported zero-retry override for its internal soft media-error policy."
      plan_output=$(
        _sys_run_bounded_probe --merge-stderr --any-status 60 4194304 \
          "$backend_program" --non-interactive list-updates </dev/null
      ) || plan_rc=$?
      case "$plan_rc" in
        0|100) ;;
        106)
          _sys_warn \
            "Zypper skipped a repository that it could not read; the records below are incomplete."
          ;;
        *)
          # Zypper exits with 105 after SIGINT or SIGTERM.
          (( plan_rc == 105 )) && plan_rc=130
          _sys_update_owner_failure "$plan_rc" "Zypper could not calculate an update plan."
          return $?
          ;;
      esac
      ;;
    apk)
      plan_output=$(
        _sys_run_bounded_probe --merge-stderr 60 4194304 \
          "$backend_program" version -l '<' </dev/null
      ) || plan_rc=$?
      (( plan_rc == 0 )) || {
        _sys_update_owner_failure "$plan_rc" "APK could not calculate an update plan."
        return $?
      }
      ;;
  esac
  (( render_platform_plan )) \
    && _sys_update_render_platform_plan "$plan_output"
  if (( dry_run )); then
    _sys_report_result planned "$package_backend candidates listed" \
      "Dry run complete; no package installation command was executed."
    return 0
  fi

  if (( ! assume_yes )); then
    if [[ ! -t 0 || ! -t 2 ]]; then
      _sys_error "Non-interactive native package updates require --yes."
      return 1
    fi
    _sys_confirm "Run this privileged dynamic $package_backend update scope?" || {
      local -i confirm_rc=$?
      case "$confirm_rc" in
        1) _sys_info "Native package update cancelled."; return 0 ;;
        130|143) return "$confirm_rc" ;;
        *) return 1 ;;
      esac
    }
  fi
  local -a privilege_prefix=()
  _sys_resolve_privilege_prefix || return 1
  privilege_prefix=("${reply[@]}")
  local privilege_label="" program_label=""
  program_label=$(_sys_display_escape "$backend_program")
  (( ${#privilege_prefix[@]} > 0 )) \
    && privilege_label="${(j: :)privilege_prefix} "
  case "$package_backend" in
    dnf)
      if [[ "$dnf_major" == 4 ]]; then
        _sys_info \
          "Privileged operation: ${privilege_label}$program_label --setopt=exit_on_lock=True --setopt=retries=1 -y upgrade --refresh"
        command "${privilege_prefix[@]}" "$backend_program" \
          --setopt=exit_on_lock=True --setopt=retries=1 \
          -y upgrade --refresh </dev/null >&2
      else
        if (( dnf5_lock_capable )); then
          _sys_dnf5_run_guarded \
            "$privilege_label" "$backend_program" "$dnf5_persistdir" \
            "${privilege_prefix[@]}"
        else
          _sys_dnf5_run_without_system_lock \
            "$privilege_label" "$backend_program" "$dnf5_persistdir" \
            "${privilege_prefix[@]}"
        fi
      fi
      ;;
    pacman)
      _sys_info \
        "Privileged operation: ${privilege_label}$program_label -Syu --noconfirm"
      command "${privilege_prefix[@]}" "$backend_program" -Syu --noconfirm \
        </dev/null >&2
      ;;
    zypper)
      _sys_info \
        "Privileged operation: ${privilege_label}$program_label refresh, then update"
      command "${privilege_prefix[@]}" "$backend_program" --non-interactive refresh \
        </dev/null >&2 \
        && command "${privilege_prefix[@]}" "$backend_program" --non-interactive update -y \
          </dev/null >&2
      ;;
    apk)
      _sys_info \
        "Privileged operation: ${privilege_label}$program_label --wait 0 update, then --wait 0 upgrade"
      command "${privilege_prefix[@]}" "$backend_program" --wait 0 update \
        </dev/null >&2 \
        && command "${privilege_prefix[@]}" "$backend_program" --wait 0 upgrade \
          </dev/null >&2
      ;;
  esac
  local -i update_rc=$?
  local detail="$package_backend upgrade completed"
  # Above 100 Zypper describes a run that ended, not an error.
  case "$package_backend:$update_rc" in
    zypper:102)
      _sys_warn "A system reboot is required to finish applying package updates."
      detail+=", reboot required"
      update_rc=0
      ;;
    zypper:103)
      _sys_warn \
        "Zypper updated itself. Run this update again to install the remaining patches."
      detail+=", patches remain"
      update_rc=0
      ;;
    zypper:105) update_rc=130 ;;
    zypper:106)
      _sys_error \
        "Zypper skipped a repository that it could not refresh, so this update is incomplete. Check it with: zypper refresh"
      return "$update_rc"
      ;;
    zypper:107)
      _sys_error \
        "Zypper installed the updates, but a package script failed. See /var/log/zypp/history."
      return "$update_rc"
      ;;
  esac
  (( update_rc == 0 )) || {
    _sys_error "The $package_backend package update failed."
    return "$update_rc"
  }
  _sys_report_result done "$detail" \
    "Native $package_backend package update completed."
}

# Aggregate applicability predicates. update-system calls them only through
# _sys_step_applies while it freezes the plan; each mirrors its step's own
# skip conditions.

_sys_update_platform_applies() {
  local package_backend
  package_backend=$(_sys_capability_value package_manager) || return 1
  _sys_has_capability "os-updates:softwareupdate" \
    && _sys_update_tool_applies softwareupdate && return 0
  [[ "$package_backend" == (dnf|pacman|zypper|apk|softwareupdate) ]] \
    && _sys_update_tool_applies "$package_backend"
}

_sys_update_snap_applies() {
  _sys_snap_ready
}

_sys_update_brew_applies() {
  _sys_update_tool_applies brew
}

typeset -g _SYS_UPDATE_PACKAGES_SOURCED=1
typeset -g +x _SYS_UPDATE_PACKAGES_SOURCED
