#!/usr/bin/env zsh
# =============================================================================
# Dev Security: dependency vulnerability audit and Bandit static analysis
# =============================================================================
#
# Loaded by dev-menu.zsh after dev-common.zsh.
# Safe to re-source; defines functions only.
#

if [[ -n "${_DEV_SECURITY_SOURCED:-}" ]] \
  && (( ${+functions[_dev_audit_environment_identity]} && ${+functions[dev-run-bandit]} )); then
  typeset -g +x _DEV_SECURITY_SOURCED
  return 0 2>/dev/null || exit 0
fi
unset _DEV_SECURITY_SOURCED

# REPLY: the identity of the environment that audit remediation reviews: the
# project root, the real .venv and .venv/bin directories, and the interpreter
# entry with the file it resolves to. Nothing is executed. Directory
# timestamps are left out because an unrelated new entry changes them.
_dev_audit_environment_identity() {
  emulate -L zsh
  local project_root="${1:-}"
  REPLY=""
  [[ "$project_root" == /* ]] || return 1
  zmodload -F zsh/stat b:zstat 2>/dev/null || return 1

  local venv_directory="${project_root}/.venv"
  local project_python="${venv_directory}/bin/python"
  local item="" identity=""
  local -A metadata=()
  for item in "$project_root" "$venv_directory" "${venv_directory}/bin"; do
    metadata=()
    zstat -LH metadata -- "$item" 2>/dev/null || return 1
    (( (metadata[mode] & 8#170000) == 8#040000 )) || return 1
    identity+="${item}:${metadata[device]}:${metadata[inode]}:${metadata[mode]}:${metadata[uid]}:${metadata[gid]}"$'\n'
  done
  for item in "$project_python" "${project_python:A}"; do
    metadata=()
    zstat -LH metadata -- "$item" 2>/dev/null || return 1
    identity+="${item}:${metadata[device]}:${metadata[inode]}:${metadata[mode]}:${metadata[uid]}:${metadata[gid]}:${metadata[size]}:${metadata[mtime]}:${metadata[ctime]}:${metadata[link]-}"$'\n'
  done
  REPLY="$identity"
}

# dev-run-audit
#   Arguments: --fix, --yes, --help
#   Non-interactive: read-only audits are supported; --fix requires --yes.
#   stdout:    the audit tool's own report.
#   Effects:   read-only unless --fix is passed, which upgrades packages.
#   Requires:  pip-audit installed in the project's .venv.
#   Status:    the backend status, 0 on decline, 1 when confirmation is
#              unavailable or a precondition fails, and 2 on bad arguments.
dev-run-audit() {
  emulate -L zsh
  _dev_validate_help_alone "$@" || return 2
  local REPLY=""

  local -i fix=0
  local -i auto_yes=0

  while (( $# > 0 )); do
    case "$1" in
      -h|--help)
        print -u2 -r -- "Usage: dev-run-audit [--fix [-y|--yes]] [-h|--help]"
        print -u2 -r -- \
          "  --fix       Attempt automatic remediation by upgrading packages."
        print -u2 -r -- \
          "  -y, --yes   Authorize --fix without asking (validation still runs)."
        return 0
        ;;
      --fix) fix=1 ;;
      --yes|-y) auto_yes=1 ;;
      *)
        _dev_argument_error dev-run-audit "$1"
        return 2
        ;;
    esac
    shift
  done

  if (( auto_yes && ! fix )); then
    _dev_error "--yes is valid only together with --fix."
    return 2
  fi

  _dev_header "Running Dependency Security Audit"

  # Remediation freezes the project, the environment, and the interpreter
  # before they are validated, so a swap between the validation and the run
  # shows up in the comparison that follows the confirmation.
  local project_root="${PWD:A}"
  local environment_identity=""
  if (( fix )) && _dev_audit_environment_identity "$project_root"; then
    environment_identity="$REPLY"
  fi

  _dev_require_venv || return $?

  local -a runner=()
  local -a reply=()
  _dev_project_python_tool_runner \
    pip-audit pip_audit "uv add --dev pip-audit" || return $?
  runner=("${reply[@]}")

  if (( fix )); then
    if [[ -z "$environment_identity" \
      || "${runner[1]}" != "${project_root}/.venv/bin/python" ]]; then
      _dev_error \
        "Could not record the project and .venv identity for remediation."
      return 1
    fi

    _dev_warn \
      "--fix upgrades vulnerable packages in ${project_root}/.venv."
    _dev_info "Planned remediation: pip-audit --fix"

    local -i previous_auto_yes=$_DEV_AUTO_YES
    local confirmation="declined"
    {
      (( auto_yes )) && _DEV_AUTO_YES=1
      _dev_confirm_outcome \
        "Upgrade vulnerable packages in the project virtual environment?" || return $?
      confirmation="$REPLY"
    } always {
      _DEV_AUTO_YES=$previous_auto_yes
    }

    case "$confirmation" in
      confirmed) ;;
      unavailable)
        _dev_error \
          "Non-interactive audit remediation requires --yes."
        return 1
        ;;
      *)
        _dev_info \
          "Cancelled. The project virtual environment was left unchanged."
        return 0
        ;;
    esac

    # The prompt can stay open while another process recreates .venv. The
    # frozen objects are compared first, without running anything, so a
    # replacement interpreter is never executed; the environment that is
    # still the reviewed one must then qualify again.
    local -i probe_status=0
    if [[ "${PWD:A}" != "$project_root" ]] \
      || ! _dev_audit_environment_identity "$project_root" \
      || [[ "$REPLY" != "$environment_identity" ]]; then
      probe_status=1
    else
      _dev_project_python_module_available pip_audit quiet || probe_status=$?
    fi
    (( probe_status == 130 || probe_status == 143 )) && return "$probe_status"
    if (( probe_status )); then
      _dev_error \
        "The project or .venv changed after authorization; refusing to continue."
      return 1
    fi

    runner+=(--fix)
  fi

  _dev_info "Auditing installed packages for known vulnerabilities..."
  "${runner[@]}"
  local -i exit_code=$?
  (( exit_code == 130 || exit_code == 143 )) && return "$exit_code"

  # pip-audit returns 1 for findings and also when it cannot finish, such as
  # without network access. Only its own report tells the two apart.
  case "$exit_code:$fix" in
    0:0) _dev_success "No known vulnerabilities found." ;;
    0:1) _dev_success "No known vulnerabilities remain." ;;
    1:*)
      _dev_warn \
        "pip-audit found vulnerabilities or could not finish (exit status: 1)."
      (( fix )) || _dev_info \
        "If its report lists vulnerable packages, run 'dev-run-audit --fix' to attempt automatic remediation."
      ;;
    *) _dev_error "pip-audit failed (exit status: $exit_code)." ;;
  esac
  return $exit_code
}

# dev-run-bandit
#   Arguments: --high-only | --help
#   stdout:    Bandit's own report.
#   Effects:   read-only.
#   Requires:  bandit, or uv with bandit as a dev dependency.
#   Status:    Bandit's status, 0 when no Python files exist, 2 on bad args.
dev-run-bandit() {
  emulate -L zsh
  _dev_validate_help_alone "$@" || return 2
  local REPLY

  # Bandit severity: -l (LOW+), -ll (MEDIUM+), -lll (HIGH only).
  # Bandit confidence: -i (LOW+), -ii (MEDIUM+), -iii (HIGH only).
  local severity="l"
  local confidence="i"

  while (( $# > 0 )); do
    case "$1" in
      -h|--help)
        print -u2 -r -- "Usage: dev-run-bandit [--high-only] [-h|--help]"
        print -u2 -r -- \
          "  --high-only   Report only high severity, high confidence findings."
        return 0
        ;;
      --high-only)
        severity="lll"
        confidence="iii"
        ;;
      *)
        _dev_argument_error dev-run-bandit "$1"
        return 2
        ;;
    esac
    shift
  done

  _dev_header "Running Bandit (Static Security Analysis)"
  _dev_validate_scan_depth || return 1

  local -a reply=()
  _dev_project_files 512 '*.py' || return $?
  local -a python_files=("${reply[@]}")

  if (( ${#python_files[@]} == 0 )); then
    _dev_report_result skipped "no Python files" \
      "No Python files found in this project."
    return 0
  fi

  reply=()
  _dev_python_tool_runner bandit "uv add --dev bandit" || return $?
  local -a runner=("${reply[@]}")

  _dev_count_noun "${#python_files[@]}" "Python file"
  _dev_info "Scanning $REPLY for security issues..."
  local -i exit_code=0 batch_status=0 offset=1
  local -a batch=()
  while (( offset <= ${#python_files[@]} )); do
    batch=("${python_files[@][$offset,$(( offset + 63 ))]}")
    "${runner[@]}" "-${severity}" "-${confidence}" --format txt -- \
      "${batch[@]}"
    batch_status=$?
    (( batch_status == 130 || batch_status == 143 )) && return $batch_status
    # A batch that Bandit could not scan outranks findings in another batch.
    (( batch_status > exit_code )) && exit_code=$batch_status
    offset=$(( offset + 64 ))
  done

  if (( exit_code == 0 )); then
    _dev_success "Bandit: no security issues found."
  elif (( exit_code == 1 )); then
    _dev_warn "Bandit found issues (exit status: 1)."
  else
    _dev_error "Bandit failed (exit status: $exit_code)."
  fi
  return $exit_code
}

typeset -g _DEV_SECURITY_SOURCED=1
typeset -g +x _DEV_SECURITY_SOURCED
