#!/usr/bin/env zsh
# =============================================================================
# Dev Update: infrastructure ownership reports and full maintenance
# =============================================================================
#
# Loaded by dev-menu.zsh after dev-common.zsh, dev-state.zsh, dev-pypi.zsh,
# dev-update-transaction.zsh, dev-update-deps.zsh, dev-update-precommit.zsh,
# and dev-update-actions.zsh.
# Safe to re-source; defines functions only.
#
# Full maintenance calls dev-clean.zsh after the suite finishes loading.
#

if [[ -n "${_DEV_UPDATE_SOURCED:-}" ]] \
  && (( ${+functions[_dev_update_report_other_brew]} && ${+functions[dev-update-all]} )); then
  typeset -g +x _DEV_UPDATE_SOURCED
  return 0 2>/dev/null || exit 0
fi
unset _DEV_UPDATE_SOURCED

# --- Terraform and TFLint ---------------------------------------------------

# Reports a Homebrew installation other than the brew on PATH, which System's
# update-brew does not drive, as the owner of <formula>.
# Usage: _dev_update_report_other_brew <formula> <prefix>
_dev_update_report_other_brew() {
  local formula="$1"
  local brew_prefix="$2"
  local upgrade_command="$brew_prefix/bin/brew upgrade $formula"
  _dev_report_result delegated "Homebrew at $brew_prefix → $upgrade_command" \
    "Managed by the Homebrew at $brew_prefix, not the brew on PATH. Update it there: $upgrade_command"
}

# dev-update-terraform
#   Arguments: --help only.
#   Effects:   reports the detected version or package manager without changing
#              the active Terraform version or installing remote code.
dev-update-terraform() {
  emulate -L zsh

  local REPLY
  _dev_parse_no_arguments dev-update-terraform "$@" || return $?
  if [[ "$REPLY" == "help" ]]; then
    print -u2 -r -- "Usage: dev-update-terraform [-h|--help]"
    print -u2 -r -- \
      "  Inspect Terraform's owner and report its update workflow."
    return 0
  fi

  _dev_header "Inspecting Terraform Update Ownership"
  _dev_require_command terraform || return 1

  local manager
  local -i detect_status=0
  manager=$(_dev_detect_terraform_manager 2>/dev/null) || detect_status=$?
  (( detect_status == 130 || detect_status == 143 )) && return "$detect_status"

  case "$manager" in
    tfenv)
      _dev_note \
        "The Developer suite does not install or select Terraform versions."
      _dev_report_result delegated "tfenv → review a pinned version" \
        "Managed by tfenv. Review a pinned version, then update it explicitly through tfenv."
      return 0
      ;;
    brew)
      _dev_report_result delegated "Homebrew → sys-menu update-brew" \
        "Managed by Homebrew. Update it there: sys-menu update-brew"
      return 0
      ;;
    brew:/*)
      _dev_update_report_other_brew terraform "${manager#brew:}"
      return 0
      ;;
    apt)
      _dev_report_result delegated "APT → sys-menu update-apt" \
        "Managed by APT. Update it there: sys-menu update-apt"
      return 0
      ;;
  esac

  _dev_warn "Terraform appears to be installed manually."
  local resolved
  resolved=$(_dev_terraform_resolved_path 2>/dev/null) \
    && _dev_info "Current binary: $resolved"
  _dev_info "For reproducible updates, install Terraform through tfenv."
  _dev_info \
    "Manual procedure: https://developer.hashicorp.com/terraform/install"
  _dev_report_result skipped "installed manually; no update owner"
  return 0
}

# dev-update-tflint
#   Effects:   reports the owning host workflow. It never mutates Homebrew and
#              refuses to run the upstream shell installer.
dev-update-tflint() {
  emulate -L zsh

  local REPLY
  _dev_parse_no_arguments dev-update-tflint "$@" || return $?
  if [[ "$REPLY" == "help" ]]; then
    print -u2 -r -- "Usage: dev-update-tflint [-h|--help]"
    print -u2 -r -- \
      "  Report TFLint's host owner or print the verified procedure."
    return 0
  fi

  _dev_header "Inspecting TFLint Update Ownership"
  _dev_require_command tflint || return 1

  local manager=""
  local -i detect_status=0
  manager=$(_dev_detect_tflint_manager 2>/dev/null) || detect_status=$?
  (( detect_status == 130 || detect_status == 143 )) && return "$detect_status"
  if [[ "$manager" == "brew" ]]; then
    _dev_report_result delegated "Homebrew → sys-menu update-brew" \
      "Managed by Homebrew. Update it there: sys-menu update-brew"
    return 0
  fi
  if [[ "$manager" == brew:/* ]]; then
    _dev_update_report_other_brew tflint "${manager#brew:}"
    return 0
  fi

  _dev_refuse_remote_installer "TFLint" \
    "ZDX could not prove that the active TFLint binary is package-managed." \
    "Install or upgrade it with a verified path:" \
    "  brew install tflint" \
    "Or download the pinned release together with its checksum file:" \
    "  https://github.com/terraform-linters/tflint/releases"
  _dev_report_result blocked "no verified update path"
  return 1
}

# --- Full maintenance -------------------------------------------------------

# Runs one planned maintenance step as an output-spec step and records it in
# the caller's dynamically scoped step_index, step_total, summary_records,
# failed_labels, retry_commands, failures, and interrupted_status. A Dev child
# runs under its telemetry label and is retried through dev-menu. A step
# delegated through _dev_delegate_sys passes an empty label, because the
# owning entrypoint records its own telemetry, and is retried through sys-menu.
# Usage: _dev_update_all_step <label> <telemetry-label> <command> [args...]
_dev_update_all_step() {
  local label="$1"
  local timed_label="$2"
  shift 2
  (( ++step_index ))

  # After an interrupted step no later step starts; each is listed as not run.
  if (( interrupted_status )); then
    summary_records+=("$label"$'\tnot-run\t\tmaintenance interrupted')
    return $interrupted_status
  fi

  _dev_step_banner "$step_index" "$step_total" "$label"
  local -a reply=()
  local -i step_status=0
  if [[ -n "$timed_label" ]]; then
    _dev_step_exec _dev_timed "$timed_label" _dev_call_step "$@" || step_status=$?
  else
    _dev_step_exec _dev_call_step "$@" || step_status=$?
  fi
  local outcome="${reply[1]:-done}" detail="${reply[2]:-}"
  local seconds="${reply[3]:-}"
  _dev_step_result "$step_index" "$step_total" "$label" "$outcome" \
    "$detail" "$seconds"
  summary_records+=("$label"$'\t'"$outcome"$'\t'"$seconds"$'\t'"$detail")
  (( step_status == 0 )) && return 0

  failures=$(( failures + 1 ))
  local REPLY
  _dev_duration_label "${seconds:-0}"
  if [[ -n "$detail" && "$detail" != "status $step_status" ]]; then
    failed_labels+=("$label — $detail ($REPLY)")
  else
    failed_labels+=("$label ($REPLY)")
  fi
  if (( step_status == 130 || step_status == 143 )); then
    interrupted_status=$step_status
    return $step_status
  fi
  local -a retry_arguments=("${(@)@:#--yes}")
  if [[ "${retry_arguments[1]:-}" == _dev_delegate_sys ]]; then
    retry_arguments[1]=sys-menu
  else
    retry_arguments=(dev-menu "${retry_arguments[@]}")
  fi
  retry_commands+=("${(j: :)${(@q)retry_arguments}}")
  return $step_status
}

# Records a planned step that an earlier result made unsafe to start. It keeps
# its number, so the banners, result lines, and summary still agree.
# Usage: _dev_update_all_skip_planned <label> <reason>
_dev_update_all_skip_planned() {
  local label="$1"
  local reason="$2"
  (( ++step_index ))
  if (( interrupted_status )); then
    summary_records+=("$label"$'\tnot-run\t\tmaintenance interrupted')
    return 0
  fi
  _dev_step_result "$step_index" "$step_total" "$label" skipped "$reason" ""
  summary_records+=("$label"$'\tskipped\t\t'"$reason")
}

# Prints the summary table, verdict, failed steps, and retry commands. A dry
# run counts its previews.
# Usage: _dev_update_all_report <counted-steps> [run|dry-run]
_dev_update_all_report() {
  local -i total="${1:-0}"
  local subject="Full maintenance" noun="step"
  [[ "${2:-run}" == dry-run ]] && subject="Full maintenance dry run" noun="preview"
  (( ${#summary_records[@]} > 0 )) \
    && _dev_print_step_summary "Maintenance Summary" "${summary_records[@]}"

  local REPLY
  _dev_count_noun "$total" "$noun"
  local steps_label="$REPLY"
  if (( interrupted_status )); then
    _dev_error \
      "Full maintenance was interrupted (status $interrupted_status); later steps did not run."
    return $interrupted_status
  fi
  if (( failures == 0 )); then
    _dev_success "$subject completed: $total of $steps_label succeeded."
    return 0
  fi
  if (( failures < total )); then
    _dev_error \
      "$subject completed with partial failures: $failures of $steps_label failed."
    if (( ${+functions[_zdx_timed_mark_partial]} )); then
      _zdx_timed_mark_partial || true
    fi
  elif (( total == 1 )); then
    _dev_error "$subject failed: the only $noun failed."
  else
    _dev_error "$subject failed: all $steps_label failed."
  fi
  local failed_label
  for failed_label in "${failed_labels[@]}"; do
    _dev_dim "• $failed_label"
  done
  if (( ${#retry_commands[@]} > 0 )); then
    _dev_info "Retry only the failed steps after resolving the errors above:"
    local retry_command
    for retry_command in "${(@u)retry_commands}"; do
      _dev_dim "$retry_command"
    done
  fi
  return 1
}

# dev-update-all
#   Arguments: --yes | --dry-run | --verbose | --help
#   Effects:   freezes the applicable scope, then runs the host uv update
#              (delegated to sys-menu update-uv-system), dependency,
#              lockfile, pre-commit, GitHub Actions, infrastructure, and
#              cleanup steps in order and prints a per-step summary.
#              Interactive cleanup confirms its exact targets immediately
#              before removal.
#              Non-interactive mutation requires --yes.
#   Status:    0 when every step succeeded, 1 when any step failed or was
#              blocked, or the status of an interrupted step.
dev-update-all() {
  local -a _DEV_CALLER_OPTIONS=("$(builtin set +o)") && emulate -L zsh
  _dev_validate_help_alone "$@" || return 2

  local -i auto_yes=0 dry_run=0 verbose=0

  while (( $# > 0 )); do
    case "$1" in
      -h|--help)
        print -u2 -r -- "Usage: dev-update-all [--dry-run] [-y|--yes] [-v|--verbose] [-h|--help]"
        print -u2 -r -- \
          "  Run the toolchain, dependency, lockfile, pre-commit, GitHub Actions,"
        print -u2 -r -- "  and cleanup steps."
        print -u2 -r -- \
          "  Steps whose project files are absent are listed as not applicable."
        print -u2 -r -- \
          "  --dry-run       Preview dependency, hook, action, and cleanup plans without installation."
        print -u2 -r -- \
          "  -y, --yes       Authorize aggregate and exact child plans without prompts."
        print -u2 -r -- \
          "  -v, --verbose   Stream tool output live and show additional detail for this run."
        return 0
        ;;
      --yes|-y)     auto_yes=1 ;;
      --dry-run)    dry_run=1 ;;
      --verbose|-v) verbose=1 ;;
      *) _dev_argument_error dev-update-all "$1"; return 2 ;;
    esac
    shift
  done

  # --verbose streams captured tool output and policy notes for this run only.
  local ZDX_VERBOSE="${ZDX_VERBOSE:-}"
  (( verbose )) && ZDX_VERBOSE=1
  # Every child step shares one metadata-interpreter resolution.
  (( ${+_DEV_RUN_PYTHON} )) || local _DEV_RUN_PYTHON=""
  local -i _DEV_PREVIEW_EXEC_TRUST=$dry_run
  local -A _DEV_PREVIEW_EXEC_IDENTITIES=()

  _dev_header "Full Project Maintenance"

  # Dynamically scoped for the step helpers above.
  local -i failures=0 interrupted_status=0 step_index=0 step_total=0
  local -a summary_records=() failed_labels=() retry_commands=()
  # The fingerprint helper records a stopped program here, not in the caller.
  local -i interrupted=0

  if (( dry_run )); then
    _dev_warn "DRY-RUN — dependency, hook, action, and cleanup steps only preview their plans."
    local -i has_pyproject=0 has_hook_config=0 has_workflows=0
    [[ -f pyproject.toml ]] && has_pyproject=1
    [[ -f .pre-commit-config.yaml ]] && has_hook_config=1
    [[ -d .github/workflows ]] && has_workflows=1
    step_total=$(( has_pyproject + (has_pyproject && has_hook_config) + has_workflows + 1 ))
    if (( has_pyproject )); then
      _dev_update_all_step "Dependency preview" "dev:dev-update-deps" \
        dev-update-deps --dry-run
    else
      summary_records+=("Dependency preview"$'\tskipped\t\tno pyproject.toml')
    fi
    if (( has_pyproject && has_hook_config )); then
      _dev_update_all_step "Pre-commit preview" "dev:dev-update-precommit" \
        dev-update-precommit --dry-run
    else
      summary_records+=("Pre-commit preview"$'\tskipped\t\tno pyproject.toml or .pre-commit-config.yaml')
    fi
    if (( has_workflows )); then
      _dev_update_all_step "GitHub Actions preview" "dev:dev-update-actions" \
        dev-update-actions --dry-run
    else
      summary_records+=("GitHub Actions preview"$'\tskipped\t\tno .github/workflows')
    fi
    _dev_update_all_step "Cleanup preview" "dev:dev-clean-all" \
      dev-clean-all --dry-run
    _dev_update_all_report "$step_total" dry-run
    return $?
  fi

  # Applicability is frozen once so the displayed plan and the executed steps
  # cannot diverge while the prompt is open.
  local -i has_pyproject=0 has_lockfile=0 has_hook_config=0
  local -i has_workflows=0 has_terraform=0 has_tflint=0
  [[ -f "pyproject.toml" ]] && has_pyproject=1
  [[ -f "uv.lock" ]] && has_lockfile=1
  [[ -f ".pre-commit-config.yaml" ]] && has_hook_config=1
  [[ -d ".github/workflows" ]] && has_workflows=1
  _dev_have_command terraform && has_terraform=1
  _dev_have_command tflint && has_tflint=1

  # Bind the hook trust decision to passive input facts, including identity.
  # The child must revalidate them even though it receives --yes.
  local _DEV_PRECOMMIT_REVIEW_CONFIG_PATH=""
  local _DEV_PRECOMMIT_REVIEW_CONFIG_FINGERPRINT=""
  local -i hook_scope_ready=1
  if (( has_pyproject && has_hook_config )); then
    _DEV_PRECOMMIT_REVIEW_CONFIG_PATH="${PWD:A}/.pre-commit-config.yaml"
    local REPLY=""
    if _dev_owned_file_identity \
      "$_DEV_PRECOMMIT_REVIEW_CONFIG_PATH" "pre-commit configuration" \
      >/dev/null \
      && _dev_update_file_fingerprint \
        "$_DEV_PRECOMMIT_REVIEW_CONFIG_PATH"; then
      _DEV_PRECOMMIT_REVIEW_CONFIG_FINGERPRINT="$REPLY"
    else
      local -i review_rc=$?
      (( review_rc == 130 || review_rc == 143 )) && return "$review_rc"
      hook_scope_ready=0
    fi
  fi

  # Only specifier queries require public PyPI. uv may use another index or
  # cached packages, and hook repositories have independent endpoints.
  local -i network_ready=1
  local _DEV_UPDATE_PYPI_STATUS=""
  if (( has_pyproject )); then
    _dev_info "Checking PyPI reachability for package specifier queries..."
    _dev_pypi_check_connectivity || {
      local -i network_rc=$?
      (( network_rc == 130 || network_rc == 143 )) && return "$network_rc"
      network_ready=0
    }
    _DEV_UPDATE_PYPI_STATUS=$(( ! network_ready ))
  fi

  # Numbered rows are the steps that will start; the others explain why a
  # step does not apply or cannot start.
  local -a plan_rows=() unplanned_rows=()
  local -i blocked_steps=0
  plan_rows+=("Host toolchain"$'\t'"Delegate uv to sys-menu; ambient Python and pip stay unchanged.")
  if (( ! has_pyproject )); then
    unplanned_rows+=($'⊘\tDependency specifiers\tnot applicable (no pyproject.toml)')
  elif (( ! network_ready )); then
    unplanned_rows+=($'✘\tDependency specifiers\tblocked (PyPI unreachable)')
    blocked_steps=1
  else
    plan_rows+=("Dependency specifiers"$'\t'"Plan, back up, and bump eligible specifiers.")
  fi
  if (( has_lockfile )); then
    plan_rows+=("Lockfile refresh"$'\t'"Upgrade uv.lock and sync the environment.")
  else
    unplanned_rows+=($'⊘\tLockfile refresh\tnot applicable (no uv.lock)')
  fi
  if (( ! has_pyproject )); then
    unplanned_rows+=($'⊘\tPre-commit hooks\tnot applicable (no pyproject.toml)')
  elif (( ! has_hook_config )); then
    unplanned_rows+=($'⊘\tPre-commit hooks\tnot applicable (no .pre-commit-config.yaml)')
  elif (( ! hook_scope_ready )); then
    unplanned_rows+=($'✘\tPre-commit hooks\tblocked (configuration identity or hash unavailable)')
    blocked_steps=$(( blocked_steps + 1 ))
  else
    plan_rows+=("Pre-commit hooks"$'\t'"Trust dynamic upstream pre-commit packages and configured hook repositories; install and execute their code, including local hooks and file rewrites.")
  fi
  if (( has_workflows )); then
    plan_rows+=("GitHub Actions"$'\t'"Pin workflow actions to newer release SHAs in the current major.")
  else
    unplanned_rows+=($'⊘\tGitHub Actions\tnot applicable (no .github/workflows)')
  fi
  (( has_terraform )) \
    && plan_rows+=("Terraform ownership"$'\t'"Report Terraform's owner and update workflow.")
  (( has_tflint )) \
    && plan_rows+=("TFLint ownership"$'\t'"Report TFLint's owner and update workflow.")
  plan_rows+=("Project cleanup"$'\t'"Review artifacts and OS junk, including junk in nested worktrees.")
  step_total=${#plan_rows[@]}

  local -a numbered_rows=()
  local -i plan_index=0
  for (( plan_index = 1; plan_index <= step_total; plan_index++ )); do
    numbered_rows+=("$plan_index"$'\t'"${plan_rows[plan_index]}")
  done
  _dev_table $'#\tStep\tAction' "${numbered_rows[@]}" "${unplanned_rows[@]}"
  if (( has_pyproject && has_hook_config && hook_scope_ready )); then
    _dev_label "Hook configuration" "$_DEV_PRECOMMIT_REVIEW_CONFIG_PATH"
    _dev_label "Configuration SHA256" \
      "${_DEV_PRECOMMIT_REVIEW_CONFIG_FINGERPRINT##*:}"
  fi
  (( network_ready )) || _dev_warn \
    "PyPI is unreachable: specifier queries are blocked; lockfile and hook updates use their own backends."
  _dev_warn \
    "This workflow changes toolchains, project files, hooks, and cleanup targets."

  local -i previous_auto_yes=$_DEV_AUTO_YES
  local maintenance_outcome="declined"
  {
    (( auto_yes )) && _DEV_AUTO_YES=1
    _dev_confirm_outcome "Execute this full maintenance plan?" || return $?
    maintenance_outcome="$REPLY"
  } always {
    _DEV_AUTO_YES=$previous_auto_yes
  }

  case "$maintenance_outcome" in
    confirmed) ;;
    unavailable)
      _dev_error \
        "Non-interactive full maintenance requires --yes."
      return 1
      ;;
    *)
      _dev_info "Cancelled. No maintenance step was started."
      return 0
      ;;
  esac

  # Host uv maintenance belongs to System; its owner reports the uv version
  # evidence to this step. Ambient Python and pip are never touched.
  _dev_update_all_step "Host toolchain" "" _dev_delegate_sys update-uv-system

  if (( ! network_ready )); then
    summary_records+=($'Dependency specifiers\tblocked\t\tPyPI unreachable')
    failed_labels+=("Dependency specifiers — PyPI unreachable")
    retry_commands+=("dev-menu dev-update-deps")
    failures=$(( failures + 1 ))
  fi

  # A stale lockfile is the only dependency outcome that must block the
  # pre-commit update: its own lock and sync would build on inconsistent
  # metadata. Every other failure leaves the project files consistent. Steps
  # that do not apply stay in the summary as skipped, in pipeline order.
  local -i lockfile_trusted=1
  _DEV_UPDATE_DEPS_OUTCOME=""
  if (( ! has_pyproject )); then
    summary_records+=($'Dependency specifiers\tskipped\t\tno pyproject.toml')
  elif (( network_ready )); then
    _dev_update_all_step "Dependency specifiers" "dev:dev-update-deps" \
      dev-update-deps --yes
    [[ "$_DEV_UPDATE_DEPS_OUTCOME" == "inconsistent" ]] \
      && lockfile_trusted=0
  fi

  if (( has_lockfile )); then
    _dev_update_all_step "Lockfile refresh" "dev:dev-update-lock" \
      dev-update-lock && lockfile_trusted=1
  else
    summary_records+=($'Lockfile refresh\tskipped\t\tno uv.lock')
  fi

  if (( ! has_pyproject )); then
    summary_records+=($'Pre-commit hooks\tskipped\t\tno pyproject.toml')
  elif (( ! has_hook_config )); then
    summary_records+=($'Pre-commit hooks\tskipped\t\tno .pre-commit-config.yaml')
  elif (( ! hook_scope_ready )); then
    summary_records+=($'Pre-commit hooks\tblocked\t\tconfiguration identity or hash unavailable')
    failed_labels+=("Pre-commit hooks — configuration identity or hash unavailable")
    retry_commands+=("dev-menu dev-update-precommit")
    failures=$(( failures + 1 ))
  elif (( lockfile_trusted )); then
    _dev_update_all_step "Pre-commit hooks" "dev:dev-update-precommit" \
      dev-update-precommit --yes
  else
    _dev_warn \
      "Skipping dev-update-precommit: dependency publication left the lockfile stale."
    _dev_update_all_skip_planned "Pre-commit hooks" "lockfile may be stale"
  fi

  # Workflow files are independent of the Python metadata, so a failed or
  # inconsistent dependency step never blocks the actions update.
  if (( has_workflows )); then
    _dev_update_all_step "GitHub Actions" "dev:dev-update-actions" \
      dev-update-actions --yes
  else
    summary_records+=($'GitHub Actions\tskipped\t\tno .github/workflows')
  fi

  if (( has_terraform )); then
    _dev_update_all_step "Terraform ownership" "dev:dev-update-terraform" \
      dev-update-terraform
  fi
  if (( has_tflint )); then
    _dev_update_all_step "TFLint ownership" "dev:dev-update-tflint" \
      dev-update-tflint
  fi

  local -a cleanup_arguments=()
  (( auto_yes )) && cleanup_arguments=(--yes)
  _dev_update_all_step "Project cleanup" "dev:dev-clean-all" \
    dev-clean-all "${cleanup_arguments[@]}"

  _dev_update_all_report "$(( step_total + blocked_steps ))"
}

typeset -g _DEV_UPDATE_SOURCED=1
typeset -g +x _DEV_UPDATE_SOURCED
