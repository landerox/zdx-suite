#!/usr/bin/env zsh
# =============================================================================
# Dev Update Python: project-selected uv runtime patch upgrade
# =============================================================================
#
# Loaded by dev-menu.zsh after dev-common.zsh and dev-state.zsh.
# Safe to re-source; defines functions only.
#

if [[ -n "${_DEV_UPDATE_PYTHON_SOURCED:-}" ]] \
  && (( ${+functions[_dev_update_python_release]} && ${+functions[dev-update-python]} )); then
  typeset -g +x _DEV_UPDATE_PYTHON_SOURCED
  return 0 2>/dev/null || exit 0
fi
unset _DEV_UPDATE_PYTHON_SOURCED

# --- Python runtime ---------------------------------------------------------

# reply: the X.Y.Z release and the release level of one CPython version, as uv
# (3.14.0rc2) or virtualenv (3.14.0.candidate.2) records it. The level is
# empty when the value records none, as in the plain 3.14.0 that virtualenv
# writes beside its version_info; otherwise both spellings of one level
# yield the same word, so two fields can be compared by what each records.
_dev_update_python_release() {
  emulate -L zsh
  local version_token="${1:-}"
  local version_pattern='^([0-9]+\.[0-9]+\.[0-9]+)((a|b|rc)([0-9]+)|\.(alpha|beta|candidate|final)\.([0-9]+))?$'
  local MATCH MBEGIN MEND
  local -a match mbegin mend
  reply=()
  [[ "$version_token" =~ $version_pattern ]] || return 1
  local release="${match[1]}" level="${match[3]}${match[4]}"
  case "${match[5]}" in
    alpha) level="a${match[6]}" ;;
    beta) level="b${match[6]}" ;;
    candidate) level="rc${match[6]}" ;;
    final) level="final${match[6]}" ;;
  esac
  reply=("$release" "$level")
}

# REPLY: the X.Y minor of a CPython release recorded by uv or virtualenv.
_dev_update_python_minor() {
  local -a reply=()
  REPLY=""
  _dev_update_python_release "${1#Python }" || return 1
  REPLY="${reply[1]%.*}"
}

# reply: the identity and exact bytes of one bounded, owner-controlled pyvenv.cfg.
_dev_update_python_config() {
  emulate -L zsh
  unsetopt multibyte force_float
  local config_path="$1" data=""
  reply=()
  [[ -f "$config_path" && "${config_path:a}" == "${config_path:A}" ]] || return 1
  zmodload -F zsh/stat b:zstat && zmodload -F zsh/system b:sysopen b:sysread || return 1
  local -i config_fd
  local -A opened=() current=()
  sysopen -r -o "$_DEV_OPEN_OPTIONS" -u config_fd -- "$config_path" 2>/dev/null || return 1
  {
    zstat -H opened -f "$(( config_fd ))" || return 1
    (( (opened[mode] & 8#170000) == 8#100000
      && opened[uid] == EUID && opened[nlink] == 1
      && opened[size] > 0 && opened[size] <= 65536 )) \
      && _dev_owner_only_write "${opened[uid]}" "${opened[gid]}" \
        "${opened[mode]}" || return 1
    sysread -i "$(( config_fd ))" -s 65537 data || return 1
    (( ${#data} == opened[size] )) && [[ "$data" != *$'\0'* ]] || return 1
    zstat -LH current -- "$config_path" || return 1
    local field
    for field in device inode uid mode nlink size mtime ctime; do
      [[ "${opened[$field]}" == "${current[$field]}" ]] || return 1
    done
    reply=("${opened[device]}:${opened[inode]}:${opened[mode]}:${opened[mtime]}:${opened[ctime]}" "$data")
  } always {
    exec {config_fd}<&-
  }
}

# reply: normalized version and implementation from the reviewed metadata.
# Comparing the same fields after uv never requires running project Python.
_dev_update_python_metadata() {
  emulate -L zsh
  setopt extendedglob
  local config_data="$1"
  reply=()
  local line key value current_version="" current_implementation=""
  local current_release="" current_level=""
  for line in "${(@f)config_data}"; do
    [[ "$line" == *=* ]] || continue
    key="${line%%=*}" value="${line#*=}"
    key="${${key##[[:space:]]#}%%[[:space:]]#}"
    value="${${value##[[:space:]]#}%%[[:space:]]#}"
    case "$key" in
      version_info|version)
        # virtualenv writes both fields: version_info carries the release
        # level that version omits. Each field is held to what it records;
        # config_data keeps the exact bytes for the recheck after the prompt.
        if ! _dev_update_python_release "$value" \
          || [[ -n "$current_release" && "$current_release" != "${reply[1]}" ]] \
          || [[ -n "$current_level" && -n "${reply[2]}" \
            && "$current_level" != "${reply[2]}" ]]; then
          _dev_error "Invalid or conflicting Python versions in pyvenv.cfg."
          return 1
        fi
        current_release="${reply[1]}"
        [[ -z "${reply[2]}" ]] || current_level="${reply[2]}"
        ;;
      implementation)
        if [[ -z "$value" || ( -n "$current_implementation" && "$current_implementation" != "$value" ) ]]; then
          _dev_error "Invalid or conflicting Python implementations in pyvenv.cfg."
          return 1
        fi
        current_implementation="$value"
        ;;
    esac
  done
  [[ -n "$current_release" ]] || { _dev_error "Missing Python version in pyvenv.cfg."; return 1; }
  # Shown as Python prints it: a pre-release keeps its level, a final does not.
  current_version="Python ${current_release}"
  [[ "$current_level" == (|final*) ]] || current_version+="$current_level"
  reply=("$current_version" "$current_implementation")
}

# Check both directories so a result cannot be attributed to a different
# environment moved into place during confirmation or installation.
_dev_update_python_environment_matches() {
  local project_root="$1" project_identity="$2" venv_identity="$3"
  local observed
  [[ "${PWD:A}" == "$project_root" ]] || return 1
  observed=$(_dev_write_directory_identity "$project_root" "Python update project directory") \
    || return 1
  [[ "$observed" == "$project_identity" ]] || return 1
  observed=$(_dev_directory_identity "$project_root/.venv" "existing Python environment") \
    || return 1
  [[ "$observed" == "$venv_identity" ]]
}

# Sets REPLY to one minor-version request safe for `uv python install
# --upgrade`. Exact and multi-version pins must be
# changed explicitly instead of being silently overridden here.
_dev_update_python_request() {
  local current_version="$1"
  REPLY=""

  local -a pin_files=()
  local candidate
  for candidate in ".python-version" ".python-versions"; do
    [[ -e "$candidate" || -L "$candidate" ]] && pin_files+=("$candidate")
  done

  if (( ${#pin_files[@]} > 1 )); then
    _dev_error \
      "Both .python-version and .python-versions exist; Python selection is ambiguous."
    return 1
  fi

  if (( ${#pin_files[@]} == 1 )); then
    local pin_file="${pin_files[1]}"
    _dev_owned_file_identity "$pin_file" "Python version pin" \
      >/dev/null || return 1

    # The health check's parser: comment lines and a CRLF ending are read as
    # uv reads them, so a pin written on Windows or by `uv python pin` works.
    if ! _dev_read_python_pin "$pin_file"; then
      _dev_info \
        "Review the project Python pin explicitly."
      return 1
    fi
    if [[ "$REPLY" != <->.<-> ]]; then
      REPLY=""
      _dev_error \
        "An exact or complex Python pin cannot be upgraded implicitly."
      _dev_info \
        "Review the project Python pin explicitly."
      return 1
    fi
    return 0
  fi

  if ! _dev_update_python_minor "$current_version"; then
    _dev_error \
      "Could not determine the current .venv Python minor version."
    _dev_info \
      "Review the project Python pin explicitly."
    return 1
  fi
}

# stdout: the fingerprint that freezes one mandatory project file. The shared
# helper answers "absent" with status 0 for a missing file, and a plan frozen
# on that word would accept the same absence at every later recheck.
_dev_update_python_input_fingerprint() {
  local target_path="$1"
  local label="$2"
  local fingerprint=""
  fingerprint=$(_dev_owned_file_fingerprint "$target_path" "$label") || return $?
  if [[ "$fingerprint" == "absent" ]]; then
    _dev_error "$label was removed while the Python update was being planned."
    return 1
  fi
  print -r -- "$fingerprint"
}

_dev_update_python_inputs_validate() {
  local project_root="$1"
  local expected_pyproject_fingerprint="$2"
  local expected_lock_fingerprint="$3"

  local current_pyproject_fingerprint
  current_pyproject_fingerprint=$(
    _dev_owned_file_fingerprint \
      "${project_root}/pyproject.toml" "pyproject.toml"
  ) || return $?
  local current_lock_fingerprint
  current_lock_fingerprint=$(
    _dev_owned_file_fingerprint "${project_root}/uv.lock" "uv.lock"
  ) || return $?

  if [[ "$current_pyproject_fingerprint" != \
      "$expected_pyproject_fingerprint" \
    || "$current_lock_fingerprint" != "$expected_lock_fingerprint" ]]; then
    _dev_error \
      "pyproject.toml or uv.lock changed during the Python update."
    return 1
  fi
}

# dev-update-python
#   Arguments: --dry-run | --yes | --help
#   Effects: upgrades the selected uv-managed CPython minor after review.
dev-update-python() {
  emulate -L zsh
  _dev_validate_help_alone "$@" || return 2

  local -i auto_yes=0 dry_run=0 show_help=0
  local option
  for option in "$@"; do
    case "$option" in
      -h|--help) show_help=1 ;;
      --dry-run) dry_run=1 ;;
      --yes|-y) auto_yes=1 ;;
      *) _dev_argument_error dev-update-python "$option"; return 2 ;;
    esac
  done
  if (( show_help )); then
    print -u2 -r -- "Usage: dev-update-python [--dry-run] [-y|--yes] [-h|--help]"
    print -u2 -r -- "  Upgrade the uv-managed CPython patch release selected by the project .venv."
    print -u2 -r -- "  --dry-run   Show the exact command without running uv."
    print -u2 -r -- "  -y, --yes   Authorize the runtime update without prompting."
    return 0
  fi

  _dev_header "Updating Python Runtime"
  local REPLY=""

  local project_root="${PWD:A}"
  local venv_path="${project_root}/.venv"
  if [[ -e "$venv_path" || -L "$venv_path" ]]; then
    if [[ ! -d "$venv_path" || -L "$venv_path" \
      || "${venv_path:a}" != "${venv_path:A}" ]]; then
      _dev_error "Refusing an unsafe .venv path."
      return 1
    fi
  fi

  if [[ ! -d "$venv_path" ]]; then
    _dev_error "A project .venv is required to select the CPython minor."
    return 1
  fi

  _dev_require_external uv || return 1
  local uv_path="$REPLY"

  local config_path="$venv_path/pyvenv.cfg"
  local -a reply=()
  _dev_update_python_config "$config_path" || {
    _dev_error "Refusing missing, unsafe or oversized Python environment metadata."
    return 1
  }
  local config_identity="${reply[1]}" config_data="${reply[2]}"
  _dev_update_python_metadata "$config_data" || return 1
  local current_version="${reply[1]}" current_implementation="${reply[2]}"
  _dev_info "Current venv Python: ${current_version:-unknown}"

  _dev_require_file "pyproject.toml" || return 1
  _dev_require_file "uv.lock" || {
    _dev_info "Create or refresh it first with: dev-update-lock"
    return 1
  }
  if [[ -z "$current_implementation" ]]; then
    _dev_error ".venv/pyvenv.cfg does not record the Python implementation."
    _dev_info "Use a uv or virtualenv environment that records implementation = CPython."
    return 1
  fi
  if [[ "$current_implementation" != "CPython" ]]; then
    _dev_error \
      "Automatic patch upgrades currently require a CPython .venv."
    _dev_info \
      "Review the project Python pin explicitly."
    return 1
  fi

  local pyproject_fingerprint
  pyproject_fingerprint=$(
    _dev_update_python_input_fingerprint \
      "${project_root}/pyproject.toml" "pyproject.toml"
  ) || return $?
  local lock_fingerprint
  lock_fingerprint=$(
    _dev_update_python_input_fingerprint "${project_root}/uv.lock" "uv.lock"
  ) || return $?

  local project_identity
  project_identity=$(
    _dev_write_directory_identity \
      "$project_root" "Python update project directory"
  ) || return 1
  local venv_identity
  venv_identity=$(
    _dev_directory_identity "$venv_path" "existing Python environment"
  ) || return 1
  _dev_update_python_request "$current_version" || return 1
  local python_request="$REPLY"
  _dev_info "Python minor selected for patch upgrade: $python_request"

  _dev_update_python_minor "$current_version"
  if [[ "$REPLY" != "$python_request" ]]; then
    _dev_error \
      "The project pin selects Python $python_request, but .venv uses ${REPLY:-another minor}."
    _dev_info \
      "Review the project pin and .venv before selecting a runtime."
    return 1
  fi
  _dev_table $'#\tStep\tCommand' \
    "1"$'\t'"Upgrade the uv-managed runtime"$'\t'"uv python install --upgrade $python_request"
  _dev_dim "This uses the user-wide uv Python installation directory."
  if (( dry_run )); then
    _dev_report_result planned "uv python install --upgrade $python_request" \
      "Dry run: 1 runtime upgrade planned; nothing was changed."
    return 0
  fi

  local -i previous_auto_yes=$_DEV_AUTO_YES
  local confirmation="declined"
  {
    (( auto_yes )) && _DEV_AUTO_YES=1
    _dev_confirm_outcome "Upgrade the uv-managed Python $python_request runtime?" || return $?
    confirmation="$REPLY"
  } always {
    _DEV_AUTO_YES=$previous_auto_yes
  }

  case "$confirmation" in
    confirmed) ;;
    unavailable)
      _dev_error \
        "Non-interactive Python runtime upgrades require --yes."
      return 1
      ;;
    *)
      _dev_report_result skipped "declined" "Cancelled. Python and .venv were left untouched."
      return 0
      ;;
  esac

  if ! _dev_update_python_environment_matches "$project_root" "$project_identity" "$venv_identity" \
    || ! _dev_update_python_config "$config_path" \
    || [[ "${reply[1]}" != "$config_identity" || "${reply[2]}" != "$config_data" ]]; then
    _dev_error \
      "The project or .venv changed after authorization; refusing to continue."
    return 1
  fi

  _dev_update_python_request "$current_version" || return 1
  if [[ "$REPLY" != "$python_request" ]]; then
    _dev_error \
      "The Python version selection changed after authorization."
    return 1
  fi
  local -i verify_status=0
  _dev_update_python_inputs_validate \
    "$project_root" "$pyproject_fingerprint" "$lock_fingerprint" || {
    verify_status=$?
    (( verify_status == 130 || verify_status == 143 )) && return "$verify_status"
    _dev_error \
      "Project inputs changed after authorization; refusing to continue."
    return 1
  }

  _dev_info "Upgrading uv-managed Python $python_request patch releases..."
  local -i install_rc=0
  command "$uv_path" python install --upgrade "$python_request" >&2 || install_rc=$?
  if (( install_rc == 130 || install_rc == 143 )); then
    _dev_report_result interrupted "status $install_rc" "Python installation interrupted."
    return $install_rc
  fi
  if (( install_rc )); then
    _dev_error \
      "Python installation failed."
    return $install_rc
  fi
  _dev_update_python_inputs_validate \
    "$project_root" "$pyproject_fingerprint" "$lock_fingerprint" || {
    verify_status=$?
    (( verify_status == 130 || verify_status == 143 )) && return "$verify_status"
    _dev_error \
      "Project inputs changed during the runtime upgrade; .venv was left untouched."
    return 1
  }

  # A user-wide install may leave this environment on its existing patch.
  # Report exactly what the same project now records, even on a no-op.
  if ! _dev_update_python_environment_matches "$project_root" "$project_identity" "$venv_identity" \
    || ! _dev_update_python_config "$config_path"; then
    _dev_error "Could not verify the project environment after the runtime upgrade."
    return 1
  fi
  _dev_update_python_metadata "${reply[2]}" || return 1
  local after_version="${reply[1]}"
  if [[ "${reply[2]}" != CPython ]] || ! _dev_update_python_minor "$after_version" \
    || [[ "$REPLY" != "$python_request" ]]; then
    _dev_error "The project environment no longer reports the reviewed CPython minor."
    return 1
  fi
  if [[ "$after_version" == "$current_version" ]]; then
    _dev_report_result current ".venv reports $current_version" \
      "The uv runtime command completed. .venv still reports $current_version."
  else
    _dev_report_result updated ".venv reports $current_version → $after_version" \
      ".venv reports $current_version → $after_version."
  fi
}

typeset -g _DEV_UPDATE_PYTHON_SOURCED=1
typeset -g +x _DEV_UPDATE_PYTHON_SOURCED
