#!/usr/bin/env bats
# shellcheck disable=SC2016,SC2030,SC2031

setup() {
  load test_helper

  export MAINT_PROBE_LOG="$TEST_TEMP_DIR/maintenance-probes.log"
  export MAINT_MUTATION_LOG="$TEST_TEMP_DIR/maintenance-mutations.log"
  export MAINT_NETWORK_LOG="$TEST_TEMP_DIR/maintenance-network.log"
  export MAINT_SHELL_LOG="$TEST_TEMP_DIR/maintenance-shell.log"
  export MAINT_SIGNAL_LOG="$TEST_TEMP_DIR/maintenance-signals.log"
  export MAINT_PLATFORM_LOG="$TEST_TEMP_DIR/maintenance-platform.log"
  export APT_ENV_LOG="$TEST_TEMP_DIR/apt-env.log"
  export MAINT_OWNER_PACKAGES=''
  : > "$MAINT_PROBE_LOG"
  : > "$MAINT_MUTATION_LOG"
  : > "$MAINT_NETWORK_LOG"
  : > "$MAINT_SHELL_LOG"
  : > "$MAINT_SIGNAL_LOG"
  : > "$MAINT_PLATFORM_LOG"
  : > "$APT_ENV_LOG"

  export MOCK_APT_FAIL_OPERATION=""

  local network_client
  for network_client in curl wget; do
    cat <<'EOF' > "$TEST_MOCK_BIN/$network_client"
#!/usr/bin/env bash
{
  printf '%s' "${0##*/}"
  printf ' %q' "$@"
  printf '\n'
} >> "$MAINT_NETWORK_LOG"
exit 97
EOF
    chmod +x "$TEST_MOCK_BIN/$network_client"
  done

  cat <<'EOF' > "$TEST_MOCK_BIN/sh"
#!/usr/bin/env bash
{
  printf 'sh'
  printf ' %q' "$@"
  printf '\n'
} >> "$MAINT_SHELL_LOG"
exit 97
EOF
  chmod +x "$TEST_MOCK_BIN/sh"

  cat <<'EOF' > "$TEST_MOCK_BIN/docker"
#!/usr/bin/env bash
{
  printf 'docker'
  printf ' %q' "$@"
  printf '\n'
} >> "$MAINT_MUTATION_LOG"
exit 97
EOF
  chmod +x "$TEST_MOCK_BIN/docker"

cat <<'EOF' > "$TEST_MOCK_BIN/kill"
#!/usr/bin/env bash
{
  printf 'kill'
  printf ' %q' "$@"
  printf '\n'
} >> "$MAINT_SIGNAL_LOG"
if [[ "${MOCK_KILL_ALLOW_TERM:-0}" == "1" \
  && "$*" == "-s TERM -- 4242" ]]; then
  exit 0
fi
exit 97
EOF
  chmod +x "$TEST_MOCK_BIN/kill"

  cat <<'EOF' > "$TEST_MOCK_BIN/apt-get"
#!/usr/bin/env bash
{
  printf 'apt-get'
  printf ' %q' "$@"
  printf '\n'
} >> "$MAINT_PROBE_LOG"

if IFS= read -r unexpected_input; then
  printf 'apt-unexpected-stdin:%s\n' "$unexpected_input" \
    >> "$MAINT_MUTATION_LOG"
  exit 98
fi

if [[ "${DEBIAN_FRONTEND:-}" != "noninteractive" \
  || "${APT_LISTCHANGES_FRONTEND:-}" != "none" \
  || -n "${APT_CONFIG+x}" \
  || -n "${http_proxy+x}" \
  || -n "${HTTP_PROXY+x}" \
  || -n "${https_proxy+x}" \
  || -n "${HTTPS_PROXY+x}" ]] \
  || /usr/bin/env | /usr/bin/grep -q '^BASH_FUNC_'; then
  printf '%s\n' 'apt-unsafe-environment' >> "$MAINT_MUTATION_LOG"
  exit 98
fi

if [[ " $* " == *" -s "* && " $* " == *" full-upgrade "* ]]; then
  printf '%s\n' \
    'Inst zdx-example [1.0] (1.1 stable [amd64])' \
    'Conf zdx-example (1.1 stable [amd64])'
  exit 0
fi

{
  printf 'apt-get'
  printf ' %q' "$@"
  printf '\n'
} >> "$MAINT_MUTATION_LOG"
if [[ -n "${MOCK_APT_FAIL_OPERATION:-}" \
  && " $* " == *" ${MOCK_APT_FAIL_OPERATION} "* ]]; then
  exit 97
fi
[[ "${MOCK_APT_MUTATIONS_SUCCEED:-0}" == "1" ]] && exit 0
exit 97
EOF
  chmod +x "$TEST_MOCK_BIN/apt-get"

  cat <<'EOF' > "$TEST_MOCK_BIN/env"
#!/usr/bin/env bash
set -u

args=("$@")
if [[ "${args[0]:-}" == "-i" ]]; then
  index=1
  while (( index < ${#args[@]} )) && [[ "${args[index]}" == *=* ]]; do
    ((index += 1))
  done
  payload="${args[index]:-}"
  case "${payload##*/}" in
    apt-config|apt-get|dpkg|dpkg-query|trusted-apt-config)
      {
        printf '%s' "$0"
        printf ' %q' "$@"
        printf '\n'
      } >> "$APT_ENV_LOG"
      assignments=("${args[@]:1:index - 1}")
      exec /usr/bin/env -i "${assignments[@]}" \
        PATH="$TEST_MOCK_BIN:/usr/sbin:/usr/bin:/sbin:/bin" \
        TEST_MOCK_BIN="$TEST_MOCK_BIN" \
        APT_ENV_LOG="$APT_ENV_LOG" \
        MAINT_PROBE_LOG="$MAINT_PROBE_LOG" \
        MAINT_MUTATION_LOG="$MAINT_MUTATION_LOG" \
        MOCK_APT_FAIL_OPERATION="${MOCK_APT_FAIL_OPERATION:-}" \
        MOCK_APT_MUTATIONS_SUCCEED="${MOCK_APT_MUTATIONS_SUCCEED:-0}" \
        MOCK_APT_CONFIG_MODE="${MOCK_APT_CONFIG_MODE:-unset}" \
        MOCK_DPKG_STATUS="${MOCK_DPKG_STATUS:-install}" \
        MOCK_DPKG_QUERY_MODE="${MOCK_DPKG_QUERY_MODE:-valid}" \
        MOCK_UNATTENDED_VERSION="${MOCK_UNATTENDED_VERSION:-0.95}" \
        "${args[@]:index}"
      ;;
  esac
fi
exec /usr/bin/env "$@"
EOF
  chmod +x "$TEST_MOCK_BIN/env"

  cat <<'EOF' > "$TEST_MOCK_BIN/apt-config"
#!/usr/bin/env bash
{
  printf 'apt-config'
  printf ' %q' "$@"
  printf '\n'
} >> "$MAINT_PROBE_LOG"
if IFS= read -r unexpected_input; then
  printf 'apt-config-unexpected-stdin:%s\n' "$unexpected_input" \
    >> "$MAINT_MUTATION_LOG"
  exit 98
fi
if [[ -n "${APT_CONFIG+x}" \
  || -n "${http_proxy+x}" \
  || -n "${HTTP_PROXY+x}" ]] \
  || /usr/bin/env | /usr/bin/grep -q '^BASH_FUNC_'; then
  printf '%s\n' 'apt-config-unsafe-environment' \
    >> "$MAINT_MUTATION_LOG"
  exit 98
fi
[[ "${1:-}" == "shell" && $# -eq 3 ]] || exit 97
case "${MOCK_APT_CONFIG_MODE:-unset}" in
  unset) ;;
  true|false)
    printf "%s='%s'\n" "$2" "$MOCK_APT_CONFIG_MODE"
    ;;
  primary-true)
    if [[ "$2" == "ZdxMinimalSteps" ]]; then
      printf "%s='true'\n" "$2"
    fi
    ;;
  compat-true)
    if [[ "$2" == "ZdxMinimalStepsCompat" ]]; then
      printf "%s='true'\n" "$2"
    fi
    ;;
  primary-false)
    if [[ "$2" == "ZdxMinimalSteps" ]]; then
      printf "%s='false'\n" "$2"
    fi
    ;;
  malformed)
    printf '%s\n' 'malformed apt-config record'
    ;;
  *) exit 97 ;;
esac
EOF
  chmod +x "$TEST_MOCK_BIN/apt-config"

  cat <<'EOF' > "$TEST_MOCK_BIN/dpkg"
#!/usr/bin/env bash
if IFS= read -r unexpected_input; then
  printf 'dpkg-unexpected-stdin:%s\n' "$unexpected_input" \
    >> "$MAINT_MUTATION_LOG"
  exit 98
fi
if [[ -n "${APT_CONFIG+x}" \
  || -n "${http_proxy+x}" \
  || -n "${HTTP_PROXY+x}" ]] \
  || /usr/bin/env | /usr/bin/grep -q '^BASH_FUNC_'; then
  printf '%s\n' 'dpkg-unsafe-environment'
  exit 0
fi
case "${1:-}" in
  --audit)
    [[ $# -eq 1 ]]
    ;;
  --compare-versions)
    [[ $# -eq 4 ]] || exit 97
    exec /usr/bin/dpkg --compare-versions "$2" "$3" "$4"
    ;;
  *)
    exit 97
    ;;
esac
EOF
  chmod +x "$TEST_MOCK_BIN/dpkg"

  cat <<'EOF' > "$TEST_MOCK_BIN/dpkg-query"
#!/usr/bin/env bash
if IFS= read -r unexpected_input; then
  printf 'dpkg-query-unexpected-stdin:%s\n' "$unexpected_input" \
    >> "$MAINT_MUTATION_LOG"
  exit 98
fi
# Ownership reads use their own finite package-state protocol; the separate
# APT readiness query below retains its strict sanitized-environment controls.
if [[ $# == 4 && "$1" == -W && "$2" == '-f=${db:Status-Status}\n' \
  && "$3" == -- && ( "$4" == fzf || "$4" == google-cloud-cli ) ]]; then
  printf '%s\n' "$*" >> "$TEST_TEMP_DIR/owner-query.calls"
  case " ${MAINT_OWNER_PACKAGES:-} " in
    *" $4 "*) printf 'installed\n'; exit 0 ;;
    *) exit 1 ;;
  esac
fi
if [[ -n "${APT_CONFIG+x}" \
  || -n "${http_proxy+x}" \
  || -n "${HTTP_PROXY+x}" ]] \
  || /usr/bin/env | /usr/bin/grep -q '^BASH_FUNC_'; then
  printf '%s\n' 'dpkg-query-unsafe-environment' \
    >> "$MAINT_MUTATION_LOG"
  exit 98
fi
[[ "${1:-}" == "--show" \
  && "${2:-}" == '--showformat=${Status}\t${Version}\n' \
  && "${3:-}" == "unattended-upgrades" \
  && $# -eq 3 ]] || exit 97
case "${MOCK_DPKG_QUERY_MODE:-valid}" in
  valid)
    printf '%s ok installed\t%s\n' \
      "${MOCK_DPKG_STATUS:-install}" \
      "${MOCK_UNATTENDED_VERSION:-0.95}"
    ;;
  malformed)
    printf '%s\n' 'deinstall ok config-files 0.95'
    ;;
  error)
    exit 73
    ;;
  *)
    exit 97
    ;;
esac
EOF
  chmod +x "$TEST_MOCK_BIN/dpkg-query"

  cat <<'EOF' > "$TEST_MOCK_BIN/starship"
#!/usr/bin/env bash
printf 'starship %s\n' "$*" >> "$MAINT_PROBE_LOG"
printf '%s\n' 'starship 1.2.3'
EOF
  chmod +x "$TEST_MOCK_BIN/starship"

  cat <<'EOF' > "$TEST_MOCK_BIN/ps"
#!/usr/bin/env bash
{
  printf 'ps'
  printf ' %q' "$@"
  printf '\n'
} >> "$MAINT_PROBE_LOG"

case " $* " in
  *" -o comm= "*) printf '%s\n' 'apt-get' ;;
  *" -o args= "*) printf '%s\n' 'brew update' ;;
  *) exit 1 ;;
esac
EOF
  chmod +x "$TEST_MOCK_BIN/ps"

  local platform_backend
  for platform_backend in dnf pacman zypper apk softwareupdate; do
    cat <<'EOF' > "$TEST_MOCK_BIN/$platform_backend"
#!/usr/bin/env bash
set -u

backend="${0##*/}"
{
  printf '%s' "$backend"
  printf ' %q' "$@"
  printf '\n'
} >> "$MAINT_PLATFORM_LOG"

case "$backend" in
  dnf)
    if [[ "$*" == "--setopt=exit_on_lock=True --setopt=retries=1 -q check-update" ]]; then
      printf '%s\n' 'zdx-example.x86_64 1.1 updates'
      exit 100
    fi
    ;;
  pacman)
    if [[ "$*" == "-Qu" ]]; then
      printf '%s\n' 'zdx-example 1.0 -> 1.1'
      exit 1
    fi
    ;;
  zypper)
    if [[ "$*" == "--non-interactive list-updates" ]]; then
      printf '%s\n' 'zdx-example | 1.1 | x86_64'
      exit 100
    fi
    ;;
  apk)
    if [[ "$*" == "version -l <" ]]; then
      printf '%s\n' 'zdx-example-1.0 < 1.1'
      exit 0
    fi
    ;;
  softwareupdate)
    if [[ "$*" == "--list" ]]; then
      printf '%s\n' 'Software Update Tool' '' 'Finding available software'
      case "${MOCK_SOFTWAREUPDATE_LIST:-installable}" in
        none)
          printf '%s\n' 'No new software available.' >&2
          ;;
        installable)
          printf '%s\n' \
            'Software Update found the following new or updated software:' \
            '* Label: ZDX Example-1.1' \
            $'\tTitle: ZDX Example, Version: 1.1, Size: 1024KiB, Recommended: YES, '
          ;;
        restart-only)
          printf '%s\n' \
            'Software Update found the following new or updated software:' \
            '* Label: macOS Sequoia 15.1-24B83' \
            $'\tTitle: macOS Sequoia 15.1, Version: 15.1, Size: 1520483KiB, Recommended: YES, Action: restart, ' \
            '* Label: ZDX Firmware-9.1' \
            $'\tTitle: ZDX Firmware, Version: 9.1, Size: 2048KiB, Recommended: YES, Action: shut down, '
          ;;
        mixed)
          printf '%s\n' \
            'Software Update found the following new or updated software:' \
            '* Label: Command Line Tools for Xcode-16.0' \
            $'\tTitle: Command Line Tools for Xcode, Version: 16.0, Size: 751509KiB, Recommended: YES, ' \
            '* Label: macOS Sequoia 15.1-24B83' \
            $'\tTitle: macOS Sequoia 15.1, Version: 15.1, Size: 1520483KiB, Recommended: YES, Action: restart, ' \
            '* Label: Safari18.1SonomaAuto-18.1' \
            $'\tTitle: Safari, Version: 18.1, Size: 196512KiB, Recommended: YES, '
          ;;
        unsafe-label)
          printf '%s\n' \
            'Software Update found the following new or updated software:' \
            '* Label: --all' \
            $'\tTitle: ZDX Example, Version: 1.1, Size: 1024KiB, Recommended: YES, '
          ;;
        unrecognized)
          printf '%s\n' 'Cannot reach the software update server.' >&2
          ;;
      esac
      exit 0
    fi
    exit "${MOCK_SOFTWAREUPDATE_INSTALL_STATUS:-0}"
    ;;
esac

exit 0
EOF
    chmod +x "$TEST_MOCK_BIN/$platform_backend"
  done
}

teardown() {
  cleanup_sandbox
}

run_maintenance_zsh() {
  local command_text="$1"
  local package_backend="${2:-unavailable}"
  local service_backend="${3:-unavailable}"
  local os_backend="${4:-linux}"
  local os_updates_backend="unavailable"
  [[ "$os_backend" == "darwin" ]] && os_updates_backend="softwareupdate"

  # The program starts in the sandbox root: a cleanup resolves the Git
  # repository of its working directory, never the checkout under test.
  run_zsh "
    builtin cd -q -- \"\$TEST_TEMP_DIR\" || return 95
    source \"\$ZSH_CUSTOM/functions/sys-menu.zsh\" || return 98
    _SYS_CAPABILITIES=(
      architecture x86_64
      environment native
      os '$os_backend'
      os_updates_backend '$os_updates_backend'
      package_manager '$package_backend'
      ports_backend unavailable
      privilege sudo
      process_backend procps
      service_manager '$service_backend'
      snapd unavailable
      wsl_interop unavailable
    )
    _SYS_CAPABILITIES_READY=1
    _sys_capabilities_refresh() { return 0; }
    command() {
      case \"\$1\" in
        _capture_apt_stdin|_capture_native_stdin|_capture_early_dnf5|_capture_dnf5_guard|_capture_dnf5_fallback)
          \"\$@\"
          return \$?
          ;;
      esac
      if [[ \"\${1:-}\" == \"-v\" && \"\${2:-}\" == \"sudo\" ]]; then
        print -r -- \"\$TEST_MOCK_BIN/sudo\"
        return 0
      fi
      if [[ \"\${1:-}\" == \"sudo\" ]]; then
        shift
        \"\$TEST_MOCK_BIN/sudo\" \"\$@\"
        return \$?
      fi
      builtin command \"\$@\"
    }
    sudo() {
      print -r -- \"Unexpected sudo function call\" >> \"\$MAINT_SHELL_LOG\"
      return 97
    }
    # Hermetic APT sources and keyrings: the host /etc/apt is never read.
    _sys_apt_key_layout() {
      reply=(\"\$TEST_TEMP_DIR/apt/sources.list\"
        \"\$TEST_TEMP_DIR/apt/sources.list.d\" \"\$EUID\"
        \"\$TEST_TEMP_DIR/apt/keyrings\")
    }
    if [[ '$package_backend' == apt ]]; then
      _sys_update_resolve_trusted_program() {
        case "\$1" in
          apt-config|dpkg|dpkg-query|env)
            REPLY="\$TEST_MOCK_BIN/\$1"
            ;;
          *)
            return 97
            ;;
        esac
      }
    else
      # Root does not own the sandbox mocks of the native backends. Tests of
      # that rule restore the real resolver from _maint_trusted_program.
      functions[_maint_trusted_program]=\"\${functions[_sys_update_resolve_trusted_program]}\"
      _sys_update_resolve_trusted_program() {
        case \"\$1\" in
          pacman|zypper|apk|snap|softwareupdate) REPLY=\"\$TEST_MOCK_BIN/\$1\" ;;
          *) _maint_trusted_program \"\$@\" ;;
        esac
      }
    fi
    $command_text
  "
}

create_maintenance_git_repo() {
  local repository="$1"
  local origin="${2-https://example.invalid/zdx-test.git}"

  mkdir -p "$repository"
  git -C "$repository" init --quiet
  git -C "$repository" \
    -c user.name='ZDX Test' \
    -c user.email='zdx-test@example.invalid' \
    commit --allow-empty --quiet -m 'test: initialize repository'
  if [[ -n "$origin" ]]; then
    git -C "$repository" remote add origin "$origin"
  fi
}

prepare_secret_plan_repositories() {
  export PLAN_ORIGIN='https://PLAN_USER:PLAN_PASSWORD@example.invalid/team/repo.git?access_token=PLAN_QUERY#PLAN_FRAGMENT'
  export PLAN_FZF="$HOME/.fzf" ZSH="$HOME/.oh-my-zsh"
  export PLAN_CUSTOM="$ZSH/custom"
  create_maintenance_git_repo "$PLAN_FZF" "$PLAN_ORIGIN"
  create_maintenance_git_repo "$ZSH" "$PLAN_ORIGIN"
  create_maintenance_git_repo "$PLAN_CUSTOM/plugins/example" "$PLAN_ORIGIN"
  mkdir -p "$PLAN_FZF/bin"
  printf '#!/usr/bin/env zsh\nprint -r -- "0.99.0 (fixture)"\n' > "$PLAN_FZF/bin/fzf"
  chmod -- 0755 "$PLAN_FZF/bin/fzf"
  export PLAN_UI="$TEST_TEMP_DIR/plan-ui" PLAN_DATA="$TEST_TEMP_DIR/plan-data"
}

assert_secret_plan_hidden() {
  local selected_command="$1"
  prepare_secret_plan_repositories
  run run_maintenance_zsh '
    ZSH_CUSTOM="$PLAN_CUSTOM"
    path=("$PLAN_FZF/bin" $path)
    brew() { return 1; }
    dpkg() { return 1; }
    _sys_step_applies() {
      case "$1" in
        update-fzf|update-omz|update-zsh-plugins) return 0 ;;
        *) return 1 ;;
      esac
    }
    '"$selected_command"' --dry-run --yes > "$PLAN_DATA" 2> "$PLAN_UI"
  '
  [ "$status" -eq 0 ]
  [ ! -s "$PLAN_DATA" ]
  local canary
  for canary in PLAN_USER PLAN_PASSWORD PLAN_QUERY PLAN_FRAGMENT; do
    run grep -F -- "$canary" "$PLAN_UI" "$PLAN_DATA"
    [ "$status" -eq 1 ]
  done
  grep -Fq -- 'example.invalid/team/repo.git' "$PLAN_UI"
  [ ! -s "$MAINT_MUTATION_LOG" ]
  assert_no_privilege_network_or_signal
}

@test "sys secret plans: fzf withholds origin credentials" { assert_secret_plan_hidden update-fzf; }
@test "sys secret plans: Oh My Zsh withholds origin credentials" { assert_secret_plan_hidden update-omz; }
@test "sys secret plans: plugin table withholds origin credentials" { assert_secret_plan_hidden update-zsh-plugins; }
@test "sys secret plans: aggregate withholds origin credentials" { assert_secret_plan_hidden update-system; }

@test "sys secret plans: credential-only origin changes still invalidate authorization" {
  export PLAN_REPOSITORY="$HOME/plan-repository"
  create_maintenance_git_repo "$PLAN_REPOSITORY" 'https://first:F414_PASSWORD_CANARY_PRIVATE47@example.invalid/repo.git?token=one'
  run run_maintenance_zsh '
    _sys_update_git_fingerprint "$HOME" "$PLAN_REPOSITORY" || return 81
    expected_fingerprint="$REPLY"
    git -C "$PLAN_REPOSITORY" remote set-url origin \
      "https://second:F414_PASSWORD_CANARY_CHANGED47@example.invalid/repo.git?token=two" || return 82
    _sys_update_git_revalidate "$HOME" "$PLAN_REPOSITORY" "$expected_fingerprint"
  '
  [ "$status" -eq 1 ]
  [[ "$output" == *"changed after authorization"* ]]
  [[ "$output" != *"F414_PASSWORD_CANARY_PRIVATE47"* && "$output" != *"F414_PASSWORD_CANARY_CHANGED47"* ]]
  [ ! -s "$MAINT_MUTATION_LOG" ]
  assert_no_privilege_network_or_signal
}

@test "sys secret plans: ordinary at-sign paths remain visible" {
  export ZSH="$HOME/.oh-my-zsh"
  create_maintenance_git_repo "$ZSH" 'https://example.invalid/team@work/repo.git'
  run run_maintenance_zsh 'update-omz --dry-run --yes'
  [ "$status" -eq 0 ]
  [[ "$output" == *'https://example.invalid/team@work/repo.git'* ]]
  assert_no_privilege_network_or_signal
}

assert_no_privilege_network_or_signal() {
  [ ! -s "$MOCK_SUDO_LOG" ]
  [ ! -s "$MAINT_NETWORK_LOG" ]
  [ ! -s "$MAINT_SHELL_LOG" ]
  [ ! -s "$MAINT_SIGNAL_LOG" ]
}

# Existing phase tests record mutations separately from the new passive
# installed-owner review. Keep the version, root, and removal observations
# inside the same sandbox executable that the real command fingerprints.
prepare_brew_review_fixture() {
  mkdir -p "$HOME/homebrew"
  mv "$TEST_MOCK_BIN/brew" "$TEST_TEMP_DIR/brew-phase-body"
  cat >"$TEST_MOCK_BIN/brew" <<'EOF'
#!/usr/bin/env bash
case "$*" in
  --version) printf 'Homebrew 4.5.0\n'; exit 0 ;;
  --prefix) printf '%s/homebrew\n' "$HOME"; exit 0 ;;
  'autoremove --dry-run'|'cleanup --dry-run') exit 0 ;;
esac
EOF
  cat "$TEST_TEMP_DIR/brew-phase-body" >>"$TEST_MOCK_BIN/brew"
  chmod -- 700 "$TEST_MOCK_BIN/brew"
}

expected_apt_call() {
  printf '%s' \
    'apt-get -o Acquire::Retries=0 -o DPkg::Lock::Timeout=0' \
    ' -o Dpkg::Use-Pty=0' \
    ' -o Dpkg::Options::=--force-confdef' \
    ' -o Dpkg::Options::=--force-confold'
  local argument
  for argument in "$@"; do
    printf ' %s' "$argument"
  done
  [[ "${1:-}" != update ]] || printf ' --error-on=any'
}

expected_apt_environment_prefix() {
  printf '%s' \
    "$TEST_MOCK_BIN/env -i HOME=/nonexistent" \
    ' XDG_CACHE_HOME=/nonexistent XDG_CONFIG_HOME=/nonexistent' \
    ' XDG_DATA_HOME=/nonexistent LC_ALL=C' \
    ' PATH=/usr/sbin:/usr/bin:/sbin:/bin TERM=dumb' \
    ' DEBIAN_FRONTEND=noninteractive APT_LISTCHANGES_FRONTEND=none'
}

expected_apt_env_call() {
  expected_apt_environment_prefix
  printf ' '
  expected_apt_call "$@"
}

expected_phased_apt_call() {
  expected_apt_call
  printf '%s' ' -o APT::Get::Always-Include-Phased-Updates=true'
  local argument
  for argument in "$@"; do
    printf ' %s' "$argument"
  done
  [[ "${1:-}" != update ]] || printf ' --error-on=any'
}

expected_phased_apt_env_call() {
  expected_apt_environment_prefix
  printf ' '
  expected_phased_apt_call "$@"
}

expected_sudo_apt_call() {
  printf 'sudo -n '
  expected_apt_env_call "$@"
}

expected_dpkg_audit_call() {
  printf '%s' \
    "$TEST_MOCK_BIN/env -i HOME=/nonexistent LC_ALL=C" \
    ' PATH=/usr/sbin:/usr/bin:/sbin:/bin TERM=dumb ' \
    "$TEST_MOCK_BIN/dpkg --audit"
}

@test "sys maintenance: aggregate update dry-run has no side effects" {
  run run_maintenance_zsh '
    _sys_step_applies() {
      case "$1" in
        update-uv-system|update-fzf|update-omz|update-zsh-plugins)
          return 0 ;;
        *) return 1 ;;
      esac
    }
    update-system --dry-run --yes --safe-only
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"System Update Plan"* ]]
  [[ "$output" != *"Oh My Zsh"* ]]
  [[ "$output" != *"Zsh Plugins"* ]]
  [[ "$output" != *"fzf"* ]]
  [ ! -s "$MAINT_MUTATION_LOG" ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: APT dry-run only calculates the upgrade plan" {
  run run_maintenance_zsh "update-apt --dry-run --yes" apt

  [ "$status" -eq 0 ]
  grep -Fq -- '-o DPkg::Lock::Timeout=0' "$MAINT_PROBE_LOG"
  grep -Fq -- '-o Acquire::Retries=0' "$MAINT_PROBE_LOG"
  grep -Fq -- '-o Dpkg::Use-Pty=0' "$MAINT_PROBE_LOG"
  grep -Fq -- '-o Dpkg::Options::=--force-confdef' "$MAINT_PROBE_LOG"
  grep -Fq -- '-o Dpkg::Options::=--force-confold' "$MAINT_PROBE_LOG"
  grep -Fq -- '-s full-upgrade' "$MAINT_PROBE_LOG"
  [ "$(cat "$APT_ENV_LOG")" = \
    "$(expected_apt_env_call -s full-upgrade)" ]
  [[ "$(cat "$APT_ENV_LOG")" != \
    *"APT::Get::Always-Include-Phased-Updates"* ]]
  [ ! -s "$MAINT_MUTATION_LOG" ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: APT uses no-wait and no-retry options for every apt-get call" {
  export MOCK_APT_MUTATIONS_SUCCEED=1
  export MOCK_SUDO_ALLOW="true,__validate__,apt-get,env"

  run run_maintenance_zsh '
    _sys_package_manager_busy() { return 1; }
    _sys_apt_dpkg_state_clean() { return 0; }
    update-apt --yes
  ' apt

  [ "$status" -eq 0 ]
  [ "$(wc -l < "$MAINT_PROBE_LOG")" -eq 4 ]
  while IFS= read -r apt_call; do
    [[ "$apt_call" == *'-o DPkg::Lock::Timeout=0'* ]]
    [[ "$apt_call" == *'-o Acquire::Retries=0'* ]]
    [[ "$apt_call" == *'-o Dpkg::Use-Pty=0'* ]]
    [[ "$apt_call" == *'-o Dpkg::Options::=--force-confdef'* ]]
    [[ "$apt_call" == *'-o Dpkg::Options::=--force-confold'* ]]
  done < "$MAINT_PROBE_LOG"
  grep -Fq -- '-s full-upgrade' "$MAINT_PROBE_LOG"
  grep -Eq -- 'apt-get .* update --error-on=any$' "$MAINT_PROBE_LOG"
  grep -Eq -- 'apt-get .* full-upgrade -y$' "$MAINT_PROBE_LOG"
  grep -Eq -- 'apt-get .* autoremove -y$' "$MAINT_PROBE_LOG"
  local expected_environment_log
  expected_environment_log=$(expected_apt_env_call -s full-upgrade)
  expected_environment_log+=$'\n'
  expected_environment_log+="$(expected_apt_env_call update)"
  expected_environment_log+=$'\n'
  expected_environment_log+="$(expected_apt_env_call full-upgrade -y)"
  expected_environment_log+=$'\n'
  expected_environment_log+="$(expected_apt_env_call autoremove -y)"
  [ "$(cat "$APT_ENV_LOG")" = "$expected_environment_log" ]
  [[ "$output" == *"Privileged operation: sudo -n apt-get update"* ]]
  [[ "$output" == *"Privileged operation: sudo -n apt-get full-upgrade -y"* ]]
  [[ "$output" == *"Privileged operation: sudo -n apt-get autoremove -y"* ]]
  [[ "$output" != *"Full invocation:"* ]]
  [[ "$output" != *"Operations: refresh indexes"* ]]
  [[ "$output" != *"XDG_CACHE_HOME=/nonexistent"* ]]
}

@test "sys maintenance: verbose APT output reveals the complete isolated invocations" {
  export MOCK_APT_MUTATIONS_SUCCEED=1
  export MOCK_SUDO_ALLOW="true,__validate__,apt-get,env"

  run run_maintenance_zsh '
    _sys_apt_plan_blocker() { REPLY=""; }
    _sys_apt_dpkg_state_clean() { return 0; }
    update-apt --yes --verbose || return $?
    print -r -- "after=${ZDX_VERBOSE-unset}"
  ' apt

  [ "$status" -eq 0 ]
  # The flag turns on the shared verbose mode for this run only.
  [[ "$output" == *"Operations: refresh indexes, full-upgrade packages, then autoremove."* ]]
  [[ "$output" == *"after=unset" ]]
  [ "$(grep -c -- 'Full invocation:' <<< "$output")" -eq 3 ]
  [[ "$output" == *"XDG_CACHE_HOME=/nonexistent"* ]]
  [[ "$output" == *"DPkg::Lock::Timeout=0"* ]]
  [[ "$output" == *"Acquire::Retries=0"* ]]
}

@test "sys maintenance: phased APT policy reaches preview and every mutation only when explicit" {
  export MOCK_APT_MUTATIONS_SUCCEED=1
  export MOCK_SUDO_ALLOW="true,__validate__,env"

  run run_maintenance_zsh '
    _sys_apt_plan_blocker() { REPLY=""; }
    _sys_apt_dpkg_state_clean() { return 0; }
    update-apt --yes --include-phased-updates
  ' apt

  [ "$status" -eq 0 ]
  local expected_environment_log
  expected_environment_log=$(expected_phased_apt_env_call -s full-upgrade)
  expected_environment_log+=$'\n'
  expected_environment_log+="$(expected_phased_apt_env_call update)"
  expected_environment_log+=$'\n'
  expected_environment_log+="$(expected_phased_apt_env_call full-upgrade -y)"
  expected_environment_log+=$'\n'
  expected_environment_log+="$(expected_phased_apt_env_call autoremove -y)"
  [ "$(cat "$APT_ENV_LOG")" = "$expected_environment_log" ]
  [ "$(grep -c -- 'Always-Include-Phased-Updates=true' \
    "$APT_ENV_LOG")" -eq 4 ]
  [ "$(grep -c -- 'Always-Include-Phased-Updates=true' \
    "$MAINT_MUTATION_LOG")" -eq 3 ]
  [ ! -s "$MAINT_SIGNAL_LOG" ]
  [ ! -s "$MAINT_NETWORK_LOG" ]
  [ ! -s "$MAINT_SHELL_LOG" ]
}

@test "sys maintenance: aggregate propagates phased consent only to APT" {
  run run_maintenance_zsh '
    _sys_step_applies() {
      [[ "$1" == "update-apt" || "$1" == "update-uv-system" ]]
    }
    _sys_apt_plan_blocker() { REPLY=""; }
    _sys_update_preauthenticate() { REPLY=0; }
    update-apt() {
      (( $# == 2 \
        && ${@[(Ie)--yes]} > 0 \
        && ${@[(Ie)--include-phased-updates]} > 0 )) || return 97
      print -r -- "apt:${(j: :)@}" >> "$MAINT_MUTATION_LOG"
    }
    update-uv-system() {
      (( $# == 0 )) || return 97
      print -r -- "uv" >> "$MAINT_MUTATION_LOG"
    }
    update-system --yes --safe-only --include-phased-updates
  ' apt

  [ "$status" -eq 0 ]
  local aggregate_apt_call
  aggregate_apt_call=$(head -n 1 "$MAINT_MUTATION_LOG")
  [[ "$aggregate_apt_call" == apt:*"--yes"* ]]
  [[ "$aggregate_apt_call" == apt:*"--include-phased-updates"* ]]
  [ "$(tail -n 1 "$MAINT_MUTATION_LOG")" = uv ]
  [ "$(wc -l < "$MAINT_MUTATION_LOG")" -eq 2 ]

  : > "$MAINT_MUTATION_LOG"
  run run_maintenance_zsh '
    _sys_step_applies() { [[ "$1" == "update-apt" ]]; }
    _sys_apt_plan_blocker() { REPLY=""; }
    _sys_update_preauthenticate() { REPLY=0; }
    update-apt() {
      [[ $# == 1 && "$1" == "--yes" ]] || return 97
      print -r -- "apt:$1" >> "$MAINT_MUTATION_LOG"
    }
    update-system --yes --safe-only
  ' apt

  [ "$status" -eq 0 ]
  [ "$(cat "$MAINT_MUTATION_LOG")" = "apt:--yes" ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: aggregate verbose mode is forwarded only to APT" {
  run run_maintenance_zsh '
    _sys_step_applies() {
      [[ "$1" == "update-apt" || "$1" == "update-uv-system" ]]
    }
    _sys_apt_plan_blocker() { REPLY=""; }
    _sys_update_preauthenticate() { REPLY=0; }
    update-apt() {
      [[ "${(j: :)@}" == "--yes --verbose" ]] || return 97
      print -r -- "apt:${(j: :)@}" >> "$MAINT_MUTATION_LOG"
    }
    update-uv-system() {
      (( $# == 0 )) || return 97
      print -r -- "uv" >> "$MAINT_MUTATION_LOG"
    }

    update-system --yes --safe-only --verbose
  ' apt

  [ "$status" -eq 0 ]
  [ "$(cat "$MAINT_MUTATION_LOG")" = $'apt:--yes --verbose\nuv' ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: every APT mutation receives closed stdin" {
  run run_maintenance_zsh '
    _SYS_PRIVILEGE_NONINTERACTIVE=1
    _sys_run_with_timeout() {
      print -r -- "Inst zdx-example [1.0] (1.1 stable [amd64])"
    }
    _sys_apt_plan_blocker() { REPLY=""; }
    _sys_apt_dpkg_state_clean() { return 0; }
    _sys_resolve_privilege_prefix() { reply=(_capture_apt_stdin); }
    _capture_apt_stdin() {
      local unexpected_input=""
      if IFS= read -r unexpected_input; then
        print -r -- "unexpected-input:$unexpected_input" \
          >> "$MAINT_MUTATION_LOG"
        return 97
      fi
      local joined=" ${(j: :)@} " operation=""
      case "$joined" in
        *" full-upgrade -y "*) operation=full-upgrade ;;
        *" autoremove -y "*) operation=autoremove ;;
        *" update "*) operation=update ;;
        *) return 97 ;;
      esac
      [[ "$1" == "$TEST_MOCK_BIN/env" \
        && "$2" == "-i" \
        && "$3" == "HOME=/nonexistent" \
        && "$4" == "XDG_CACHE_HOME=/nonexistent" \
        && "$5" == "XDG_CONFIG_HOME=/nonexistent" \
        && "$6" == "XDG_DATA_HOME=/nonexistent" \
        && "$7" == "LC_ALL=C" \
        && "$8" == "PATH=/usr/sbin:/usr/bin:/sbin:/bin" \
        && "$9" == "TERM=dumb" \
        && "${10}" == "DEBIAN_FRONTEND=noninteractive" \
        && "${11}" == "APT_LISTCHANGES_FRONTEND=none" \
        && "${12}" == "apt-get" ]] || return 97
      print -r -- "stdin:closed:$operation" >> "$MAINT_MUTATION_LOG"
    }

    update-apt --yes <<< "untrusted-apt-input"
  ' apt

  [ "$status" -eq 0 ]
  [ "$(cat "$MAINT_MUTATION_LOG")" = \
    $'stdin:closed:update\nstdin:closed:full-upgrade\nstdin:closed:autoremove' ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: APT drops hostile caller environment and functions" {
  export APT_CONFIG="$TEST_TEMP_DIR/secret-apt.conf"
  export HTTP_PROXY="http://apt-secret.example.invalid:8080"
  export http_proxy="http://lower-apt-secret.example.invalid:8080"
  hostile_apt_environment() {
    printf '%s\n' 'hostile-exported-function-ran' \
      >> "$MAINT_MUTATION_LOG"
  }
  export -f hostile_apt_environment

  run run_maintenance_zsh '
    env() {
      print -r -- "hostile-env-function-ran" >> "$MAINT_MUTATION_LOG"
      return 97
    }
    _sys_package_manager_busy() { return 1; }
    update-apt --dry-run --yes <<< "untrusted-apt-input"
  ' apt

  [ "$status" -eq 0 ]
  [ "$(cat "$APT_ENV_LOG")" = \
    "$(expected_apt_env_call -s full-upgrade)" ]
  [ ! -s "$MAINT_MUTATION_LOG" ]
  [[ "$output" != *"apt-secret"* ]]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: Snap list timeout and errors fail visibly" {
  cat <<'EOF' > "$TEST_MOCK_BIN/snap"
#!/usr/bin/env bash
exit 97
EOF
  chmod +x "$TEST_MOCK_BIN/snap"

  run run_maintenance_zsh '
    _sys_snap_ready() { return 0; }
    _sys_run_bounded_probe() { return 124; }
    update-snap --dry-run
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"Snap"* ]]
  [[ "$output" == *"timed out"* ]]
  [[ "$output" != *"No Snap refreshes"* ]]
  assert_no_privilege_network_or_signal

  run run_maintenance_zsh '
    _sys_snap_ready() { return 0; }
    _sys_run_bounded_probe() { return 73; }
    update-snap --dry-run
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"Snap"* ]]
  [[ "$output" == *"could not calculate"* ]]
  [[ "$output" != *"No Snap refreshes"* ]]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: unattended-upgrade fingerprints accept only the automatic identity" {
  run run_maintenance_zsh '
    _sys_apt_validate_unattended_fingerprint \
      $'"'"'unattended-upgrade\t4242\t0\t998877\tunattended-upgr\tapt-daily-upgrade.service\t/usr/bin/unattended-upgrade'"'"'
  ' apt

  [ "$status" -eq 0 ]

  local invalid_fingerprint
  for invalid_fingerprint in \
    $'unattended-upgrade\t4242\t1000\t998877\tunattended-upgr\tapt-daily-upgrade.service\t/usr/bin/unattended-upgrade' \
    $'unattended-upgrade\t4242\t0\t998877\tdpkg\tapt-daily-upgrade.service\t/usr/bin/unattended-upgrade' \
    $'unattended-upgrade\t4242\t0\t998877\tunattended-upgr\tuser.slice\t/usr/bin/unattended-upgrade' \
    $'unattended-upgrade\t4242\t0\t998877\tunattended-upgr\tapt-daily.service\t/tmp/unattended-upgrade'; do
    export INVALID_APT_FINGERPRINT="$invalid_fingerprint"
    run run_maintenance_zsh \
      '_sys_apt_validate_unattended_fingerprint "$INVALID_APT_FINGERPRINT"' \
      apt
    [ "$status" -eq 2 ]
  done

  assert_no_privilege_network_or_signal
}

@test "sys maintenance: unattended fingerprint requires caught SIGTERM and enabled minimal steps" {
  export APT_PROC_ROOT="$TEST_TEMP_DIR/proc-fixture"
  export APT_PROGRAM_CHECK_LOG="$TEST_TEMP_DIR/apt-program-check.log"
  : > "$APT_PROGRAM_CHECK_LOG"
  local proc_dir="$APT_PROC_ROOT/4242"
  mkdir -p "$proc_dir"
  {
    printf '%s' '4242 (unattended-upgr) S'
    local stat_field
    for ((stat_field = 4; stat_field <= 21; stat_field++)); do
      printf '%s' ' 0'
    done
    printf '%s\n' ' 998877'
  } > "$proc_dir/stat"
  printf '%s\n' \
    '0::/system.slice/apt-daily-upgrade.service' \
    > "$proc_dir/cgroup"
  printf '/usr/bin/python3\0/usr/bin/unattended-upgrade\0' \
    > "$proc_dir/cmdline"

  local sigcgt_lines expected_status record
  for record in \
    'valid|0' \
    'missing|1' \
    'zero|1' \
    'malformed|1' \
    'duplicate|1' \
    'short|1' \
    'long|1'; do
    IFS='|' read -r sigcgt_lines expected_status <<< "$record"
    case "$sigcgt_lines" in
      valid) sigcgt_lines=$'SigCgt:\t0000000000004000' ;;
      missing) sigcgt_lines='' ;;
      zero) sigcgt_lines=$'SigCgt:\t0000000000000000' ;;
      malformed) sigcgt_lines=$'SigCgt:\t000000000000zzzz' ;;
      duplicate)
        sigcgt_lines=$'SigCgt:\t0000000000004000\nSigCgt:\t0000000000004000'
        ;;
      short) sigcgt_lines=$'SigCgt:\t400' ;;
      long) sigcgt_lines=$'SigCgt:\t00000000000004000' ;;
    esac
    printf 'Name:\tunattended-upgr\nUid:\t0\t0\t0\t0\n%s\n' \
      "$sigcgt_lines" > "$proc_dir/status"

    run run_maintenance_zsh '
      typeset fingerprint_source="$functions[_sys_apt_unattended_fingerprint]"
      fingerprint_source="${fingerprint_source//\/proc/\$APT_PROC_ROOT}"
      functions[_sys_apt_unattended_fingerprint]="$fingerprint_source"
      _sys_apt_read_unattended_pid() { REPLY=4242; }
      _sys_apt_unattended_program_trusted() {
        print -r -- checked >> "$APT_PROGRAM_CHECK_LOG"
        REPLY=/usr/bin/unattended-upgrade
      }
      zstat() {
        [[ "$1" == "-H" && -n "$2" ]] || return 97
        eval "$2=(uid 0 nlink 1 mode 33261)"
      }
      _sys_apt_unattended_fingerprint || return $?
      print -r -- "$REPLY"
    ' apt

    if [ "$status" -ne "$expected_status" ]; then
      printf 'fingerprint case %s: expected %s, got %s: %s\n' \
        "$record" "$expected_status" "$status" "$output" >&2
      return 1
    fi
    if [ "$expected_status" -eq 0 ]; then
      [ "$output" = \
        $'unattended-upgrade\t4242\t0\t998877\tunattended-upgr\tapt-daily-upgrade.service\t/usr/bin/unattended-upgrade' ]
    fi
  done

  printf 'Name:\tunattended-upgr\nUid:\t0\t0\t0\t0\n%s\n' \
    $'SigCgt:\t0000000000004000' > "$proc_dir/status"
  local process_argument
  for record in \
    'separator|--|0' \
    'short-prefix|--n|1' \
    'no-prefix|--no|1' \
    'minimal-prefix|--no-m|1' \
    'long-prefix|--no-minimal|1' \
    'exact-disable|--no-minimal-upgrade-steps|1'; do
    IFS='|' read -r sigcgt_lines process_argument expected_status \
      <<< "$record"
    printf '/usr/bin/unattended-upgrade\0%s\0' "$process_argument" \
      > "$proc_dir/cmdline"

    run run_maintenance_zsh '
      typeset fingerprint_source="$functions[_sys_apt_unattended_fingerprint]"
      fingerprint_source="${fingerprint_source//\/proc/\$APT_PROC_ROOT}"
      functions[_sys_apt_unattended_fingerprint]="$fingerprint_source"
      _sys_apt_read_unattended_pid() { REPLY=4242; }
      _sys_apt_unattended_program_trusted() {
        print -r -- checked >> "$APT_PROGRAM_CHECK_LOG"
        REPLY=/usr/bin/unattended-upgrade
      }
      zstat() {
        [[ "$1" == "-H" && -n "$2" ]] || return 97
        eval "$2=(uid 0 nlink 1 mode 33261)"
      }
      _sys_apt_unattended_fingerprint || return $?
      print -r -- "$REPLY"
    ' apt

    if [ "$status" -ne "$expected_status" ]; then
      printf 'fingerprint argv case %s: expected %s, got %s: %s\n' \
        "$record" "$expected_status" "$status" "$output" >&2
      return 1
    fi
  done

  [ "$(wc -l < "$APT_PROGRAM_CHECK_LOG")" -eq 2 ]

  assert_no_privilege_network_or_signal
}

@test "sys maintenance: unattended takeover freezes one trusted version record" {
  skip_on_darwin "APT, dpkg, and unattended-upgrade exist only on Debian-based Linux"
  export MOCK_KILL_ALLOW_TERM=1
  export MOCK_SUDO_ALLOW="kill"
  export APT_CONFIG="$TEST_TEMP_DIR/secret-apt.conf"
  export HTTP_PROXY="http://apt-version-secret.example.invalid:8080"
  printf '%s\n' \
    'Unattended-Upgrade::MinimalSteps "true";' \
    'Unattended-Upgrades::MinimalSteps "true";' \
    > "$APT_CONFIG"

  local hostile_bin="$TEST_TEMP_DIR/hostile-apt-tools"
  local hostile_log="$TEST_TEMP_DIR/hostile-apt-tools.log"
  mkdir -p "$hostile_bin"
  : > "$hostile_log"
  export HOSTILE_APT_TOOL_LOG="$hostile_log"
  local hostile_tool
  for hostile_tool in apt-config cat dpkg dpkg-query env head timeout; do
    cat <<'EOF' > "$hostile_bin/$hostile_tool"
#!/usr/bin/env bash
printf '%s\n' "${0##*/}" >> "$HOSTILE_APT_TOOL_LOG"
if [[ "${0##*/}" == "apt-config" ]]; then
  printf "%s='true'\n" "${2:-ZdxMinimalSteps}"
fi
exit 0
EOF
    chmod +x "$hostile_bin/$hostile_tool"
  done

  hostile_apt_version_function() {
    printf '%s\n' 'hostile-version-function-ran' \
      >> "$HOSTILE_APT_TOOL_LOG"
  }
  export -f hostile_apt_version_function

  local version config_mode query_mode package_status expected_status
  local test_case
  for test_case in \
    '0.93|true|valid|install|1' \
    '0.94|unset|valid|install|1' \
    '0.94|primary-true|valid|install|0' \
    '0.94|compat-true|valid|install|0' \
    '0.95|unset|valid|install|0' \
    '0.95|primary-false|valid|install|1' \
    '0.95|unset|valid|hold|0' \
    '1:0.93|true|valid|install|1' \
    '1:0.95|unset|valid|install|0' \
    '0.95|true|malformed|install|1' \
    '0.95|true|error|install|1'; do
    IFS='|' read -r \
      version config_mode query_mode package_status expected_status \
      <<< "$test_case"
    export MOCK_UNATTENDED_VERSION="$version"
    export MOCK_APT_CONFIG_MODE="$config_mode"
    export MOCK_DPKG_QUERY_MODE="$query_mode"
    export MOCK_DPKG_STATUS="$package_status"
    : > "$APT_ENV_LOG"
    : > "$MAINT_MUTATION_LOG"
    : > "$MAINT_SIGNAL_LOG"
    : > "$MOCK_SUDO_LOG"

    run run_maintenance_zsh '
      PATH="'$hostile_bin':$PATH"
      _SYS_PRIVILEGE_NONINTERACTIVE=1
      _sys_apt_kill_program() { REPLY="$TEST_MOCK_BIN/kill"; }
      _sys_apt_unattended_fingerprint_matches() { return 0; }
      _sys_apt_request_automatic_yield \
        $'"'"'unattended-upgrade\t4242\t0\t998877\tunattended-upgr\tapt-daily-upgrade.service\t/usr/bin/unattended-upgrade'"'"' \
        <<< "untrusted-version-probe-input"
    ' apt

    [ "$status" -eq "$expected_status" ]
    [ "$(grep -c -- '/dpkg-query ' "$APT_ENV_LOG")" -eq 1 ]
    [ ! -s "$MAINT_MUTATION_LOG" ]
    [ ! -s "$HOSTILE_APT_TOOL_LOG" ]
    [[ "$(cat "$APT_ENV_LOG")" != *"apt-version-secret"* ]]
    [[ "$output" != *"apt-version-secret"* ]]
    if [ "$expected_status" -eq 0 ]; then
      [ "$(cat "$MAINT_SIGNAL_LOG")" = "kill -s TERM -- 4242" ]
      [ "$(cat "$MOCK_SUDO_LOG")" = \
        "sudo -n $TEST_MOCK_BIN/kill -s TERM -- 4242" ]
    else
      [ ! -s "$MAINT_SIGNAL_LOG" ]
      [ ! -s "$MOCK_SUDO_LOG" ]
    fi
  done
}

@test "sys maintenance: cooperative APT takeover sends only one validated SIGTERM" {
  export MOCK_KILL_ALLOW_TERM=1
  export MOCK_SUDO_ALLOW="__validate__,kill"
  # These words and the space are path data, not extra privileged operations.
  local kill_fixture_dir="$TEST_TEMP_DIR/rm-lock-systemctl-KILL fixture"
  mkdir -m 700 "$kill_fixture_dir"
  export APT_KILL_PROGRAM="$kill_fixture_dir/kill"
  cp "$TEST_MOCK_BIN/kill" "$APT_KILL_PROGRAM"
  local fingerprint=$'unattended-upgrade\t4242\t0\t998877\tunattended-upgr\tapt-daily-upgrade.service\t/usr/bin/unattended-upgrade'
  export APT_AUTOMATIC_FINGERPRINT="$fingerprint"

  run run_maintenance_zsh '
    _sys_apt_minimal_steps_enabled() { return 0; }
    _sys_apt_kill_program() {
      REPLY="$APT_KILL_PROGRAM"
    }
    _sys_apt_unattended_fingerprint() {
      REPLY="$APT_AUTOMATIC_FINGERPRINT"
    }
    _sys_apt_unattended_fingerprint_matches() {
      [[ "$1" == "$APT_AUTOMATIC_FINGERPRINT" ]]
    }

    _sys_apt_request_automatic_yield "$APT_AUTOMATIC_FINGERPRINT"
  ' apt

  [ "$status" -eq 0 ]
  [ "$(cat "$MAINT_SIGNAL_LOG")" = "kill -s TERM -- 4242" ]
  if (( EUID == 0 )); then
    [ ! -s "$MOCK_SUDO_LOG" ]
  else
    local expected_sudo_log
    expected_sudo_log=$(
      printf 'sudo -v\nsudo'
      printf ' %q' -n "$APT_KILL_PROGRAM" -s TERM -- 4242
    )
    [ "$(cat "$MOCK_SUDO_LOG")" = "$expected_sudo_log" ]
  fi
  [ ! -s "$MAINT_MUTATION_LOG" ]
  [ ! -s "$MAINT_NETWORK_LOG" ]
  [ ! -s "$MAINT_SHELL_LOG" ]
}

@test "sys maintenance: identity change during sudo prevents APT signaling" {
  export MOCK_KILL_ALLOW_TERM=1
  export MOCK_SUDO_ALLOW="__validate__,kill"
  local fingerprint=$'unattended-upgrade\t4242\t0\t998877\tunattended-upgr\tapt-daily.service\t/usr/bin/unattended-upgrade'
  export APT_AUTOMATIC_FINGERPRINT="$fingerprint"

  run run_maintenance_zsh '
    _sys_apt_minimal_steps_enabled() { return 0; }
    _sys_apt_kill_program() {
      REPLY="$TEST_MOCK_BIN/kill"
    }
    _sys_apt_unattended_fingerprint() {
      REPLY="$APT_AUTOMATIC_FINGERPRINT"
    }
    typeset -i identity_checks=0
    _sys_apt_unattended_fingerprint_matches() {
      (( ++identity_checks == 1 ))
    }

    _sys_apt_request_automatic_yield "$APT_AUTOMATIC_FINGERPRINT"
  ' apt

  [ "$status" -eq 1 ]
  [[ "$output" == *"changed during authentication"* ]]
  [ ! -s "$MAINT_SIGNAL_LOG" ]
  if (( EUID == 0 )); then
    [ ! -s "$MOCK_SUDO_LOG" ]
  else
    [ "$(cat "$MOCK_SUDO_LOG")" = "sudo -v" ]
  fi
  [ ! -s "$MAINT_MUTATION_LOG" ]
  [ ! -s "$MAINT_NETWORK_LOG" ]
  [ ! -s "$MAINT_SHELL_LOG" ]
}

@test "sys maintenance: disabled minimal steps fail immediately without signaling" {
  export MOCK_KILL_ALLOW_TERM=1
  export MOCK_SUDO_ALLOW="__validate__,kill"
  local fingerprint=$'unattended-upgrade\t4242\t0\t998877\tunattended-upgr\tapt-daily.service\t/usr/bin/unattended-upgrade'
  export APT_AUTOMATIC_FINGERPRINT="$fingerprint"

  run run_maintenance_zsh '
    _sys_apt_minimal_steps_enabled() { return 1; }
    _sys_apt_request_automatic_yield "$APT_AUTOMATIC_FINGERPRINT"
  ' apt

  [ "$status" -eq 1 ]
  [[ "$output" != *"waiting"* ]]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: exact automatic APT owner gets one TERM without polling" {
  export MOCK_KILL_ALLOW_TERM=1
  export MOCK_SUDO_ALLOW="__validate__,kill"
  # These words and the space are path data, not extra privileged operations.
  local kill_fixture_dir="$TEST_TEMP_DIR/rm-lock-systemctl-KILL fixture"
  mkdir -m 700 "$kill_fixture_dir"
  export APT_KILL_PROGRAM="$kill_fixture_dir/kill"
  cp "$TEST_MOCK_BIN/kill" "$APT_KILL_PROGRAM"
  local fingerprint=$'unattended-upgrade\t4242\t0\t998877\tunattended-upgr\tapt-daily-upgrade.service\t/usr/bin/unattended-upgrade'
  export APT_AUTOMATIC_FINGERPRINT="$fingerprint"

  run run_maintenance_zsh '
    _sys_package_manager_busy() {
      print -r -- "unexpected-busy:$1" >> "$MAINT_PROBE_LOG"
      return 97
    }
    _sys_apt_minimal_steps_enabled() { return 0; }
    _sys_apt_kill_program() {
      REPLY="$APT_KILL_PROGRAM"
    }
    _sys_apt_unattended_fingerprint() {
      REPLY="$APT_AUTOMATIC_FINGERPRINT"
    }
    _sys_apt_unattended_fingerprint_matches() {
      [[ "$1" == "$APT_AUTOMATIC_FINGERPRINT" ]]
    }
    _sys_wait_for_package_manager() {
      print -r -- "unexpected-wait:$1" >> "$MAINT_MUTATION_LOG"
      return 97
    }
    _sys_package_lock_pause() {
      print -r -- "unexpected-pause:$1" >> "$MAINT_MUTATION_LOG"
      return 97
    }
    sleep() {
      print -r -- "unexpected-sleep:$*" >> "$MAINT_MUTATION_LOG"
      return 97
    }
    _sys_apt_dpkg_state_clean() {
      print -r -- "dpkg-clean" >> "$MAINT_MUTATION_LOG"
    }

    _sys_apt_prepare_transaction "$APT_AUTOMATIC_FINGERPRINT"
  ' apt

  [ "$status" -eq 0 ]
  [ "$(cat "$MAINT_SIGNAL_LOG")" = "kill -s TERM -- 4242" ]
  if grep -q '^unexpected-busy:' "$MAINT_PROBE_LOG"; then
    return 1
  fi
  [ "$(cat "$MAINT_MUTATION_LOG")" = "dpkg-clean" ]
  [[ "$output" == *"Cooperative takeover"* ]]
  [[ "$output" != *"waiting"* ]]
  if (( EUID == 0 )); then
    [ ! -s "$MOCK_SUDO_LOG" ]
  else
    local expected_sudo_log
    expected_sudo_log=$(
      printf 'sudo -v\nsudo'
      printf ' %q' -n "$APT_KILL_PROGRAM" -s TERM -- 4242
    )
    [ "$(cat "$MOCK_SUDO_LOG")" = "$expected_sudo_log" ]
  fi
}

@test "sys maintenance: cancellation occurs before any cooperative APT action" {
  run run_maintenance_zsh '
    _sys_apt_prepare_transaction() {
      print -r -- "unexpected-takeover" >> "$MAINT_MUTATION_LOG"
      return 97
    }
    update-apt
  ' apt

  [ "$status" -eq 1 ]
  [[ "$output" == *"require --yes"* ]]
  [ ! -s "$MAINT_MUTATION_LOG" ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: a generic APT owner cannot gate the native no-wait attempt" {
  export MOCK_SUDO_ALLOW="env"

  run run_maintenance_zsh '
    _sys_step_applies() {
      [[ "$1" == "update-apt" || "$1" == "update-uv-system" ]]
    }
    _sys_package_manager_busy() {
      print -r -- "unexpected-generic-busy:$1" >> "$MAINT_PROBE_LOG"
      return 97
    }
    _sys_apt_unattended_fingerprint() {
      return 1
    }
    _sys_wait_for_package_manager() {
      print -r -- "unexpected-wait:$1" >> "$MAINT_MUTATION_LOG"
      return 97
    }
    _sys_package_lock_pause() {
      print -r -- "unexpected-pause:$1" >> "$MAINT_MUTATION_LOG"
      return 97
    }
    sleep() {
      print -r -- "unexpected-sleep:$*" >> "$MAINT_MUTATION_LOG"
      return 97
    }
    _sys_apt_dpkg_state_clean() {
      print -r -- "dpkg-clean" >> "$MAINT_MUTATION_LOG"
    }
    _sys_update_preauthenticate() { return 0; }
    update-uv-system() {
      print -r -- "update-uv-system" >> "$MAINT_MUTATION_LOG"
    }

    update-system --yes --safe-only
  ' apt

  [ "$status" -eq 1 ]
  if grep -q '^unexpected-generic-busy:' "$MAINT_PROBE_LOG"; then
    return 1
  fi
  local apt_update_call
  apt_update_call=$(expected_apt_call update)
  [ "$(cat "$MAINT_MUTATION_LOG")" = \
    "dpkg-clean"$'\n'"$apt_update_call"$'\n'"dpkg-clean"$'\n'"update-uv-system" ]
  [ "$(cat "$MOCK_SUDO_LOG")" = \
    "$(expected_sudo_apt_call update)" ]
  [[ "$output" != *"APT is currently busy"* ]]
  [[ "$output" == *"APT index update failed"* ]]
  [[ "$output" == *"System update completed with partial failures"* ]]
  [[ "$output" != *"waiting"* ]]
  [[ "$output" != *"Deferring"* ]]
  [[ "$output" != *"Retrying"* ]]
  [ ! -s "$MAINT_SIGNAL_LOG" ]
  [ ! -s "$MAINT_NETWORK_LOG" ]
  [ ! -s "$MAINT_SHELL_LOG" ]
}

@test "sys maintenance: APT takeover opt-out uses one native attempt without signaling" {
  export MOCK_SUDO_ALLOW="true,__validate__,env"

  run run_maintenance_zsh '
    SYS_APT_AUTOMATIC_TAKEOVER=0
    _sys_package_manager_busy() {
      print -r -- "unexpected-generic-busy:$1" >> "$MAINT_PROBE_LOG"
      return 97
    }
    _sys_apt_unattended_fingerprint() {
      print -r -- "unexpected-fingerprint" >> "$MAINT_MUTATION_LOG"
      return 97
    }
    _sys_wait_for_package_manager() {
      print -r -- "unexpected-wait:$1" >> "$MAINT_MUTATION_LOG"
      return 97
    }
    _sys_apt_dpkg_state_clean() {
      print -r -- "dpkg-clean" >> "$MAINT_MUTATION_LOG"
    }

    update-apt --yes
  ' apt

  [ "$status" -eq 1 ]
  if grep -q '^unexpected-generic-busy:' "$MAINT_PROBE_LOG"; then
    return 1
  fi
  local apt_update_call
  apt_update_call=$(expected_apt_call update)
  [ "$(cat "$MAINT_MUTATION_LOG")" = \
    "dpkg-clean"$'\n'"$apt_update_call"$'\n'"dpkg-clean" ]
  local expected_sudo_log=$'sudo -n true\nsudo -n -v\n'
  expected_sudo_log+="$(expected_sudo_apt_call update)"
  [ "$(cat "$MOCK_SUDO_LOG")" = \
    "$expected_sudo_log" ]
  [[ "$output" != *"waiting"* ]]
  [[ "$output" != *"Retrying"* ]]
  [ ! -s "$MAINT_SIGNAL_LOG" ]
  [ ! -s "$MAINT_NETWORK_LOG" ]
  [ ! -s "$MAINT_SHELL_LOG" ]
}

@test "sys maintenance: malformed APT takeover configuration fails closed" {
  local entry value
  for entry in _sys_apt_plan_blocker 'update-apt --yes'; do
    for value in yes ''; do
      export SYS_APT_AUTOMATIC_TAKEOVER="$value"
      run run_maintenance_zsh '
        _sys_package_manager_busy() {
          print -r -- "unexpected-generic-busy:$1" >> "$MAINT_PROBE_LOG"
          return 97
        }

        '"$entry"'
      ' apt

      [ "$status" -eq 2 ]
      [[ "$output" == *"must be exactly 0 or 1"* ]]
      # Neither a busy check nor the APT simulation ran.
      [ ! -s "$MAINT_PROBE_LOG" ]
      [ ! -s "$MAINT_MUTATION_LOG" ]
      assert_no_privilege_network_or_signal
    done
  done
}

@test "sys maintenance: exact unattended fingerprint remains eligible for takeover" {
  local fingerprint=$'unattended-upgrade\t4242\t0\t998877\tunattended-upgr\tapt-daily-upgrade.service\t/usr/bin/unattended-upgrade'
  export APT_AUTOMATIC_FINGERPRINT="$fingerprint"

  run run_maintenance_zsh '
    _sys_package_manager_busy() {
      print -r -- "unexpected-generic-busy:$1" >> "$MAINT_PROBE_LOG"
      return 97
    }
    _sys_apt_unattended_fingerprint() {
      REPLY="$APT_AUTOMATIC_FINGERPRINT"
    }
    _sys_apt_minimal_steps_enabled() { return 0; }
    _sys_apt_plan_blocker || return $?
    print -r -- "$REPLY"
  ' apt

  [ "$status" -eq 0 ]
  [[ "$output" == *"Proposed APT takeover"* ]]
  [[ "$output" == *"$APT_AUTOMATIC_FINGERPRINT"* ]]
  if grep -q '^unexpected-generic-busy:' "$MAINT_PROBE_LOG"; then
    return 1
  fi
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: an ineligible automatic updater leaves no takeover fingerprint" {
  export APT_AUTOMATIC_FINGERPRINT=$'unattended-upgrade\t4242\t0\t998877\tunattended-upgr\tapt-daily.service\t/usr/bin/unattended-upgrade'
  export MOCK_APT_CONFIG_MODE=false

  run run_maintenance_zsh '
    _sys_apt_unattended_fingerprint() {
      REPLY="$APT_AUTOMATIC_FINGERPRINT"
    }
    _sys_apt_plan_blocker || return $?
    print -r -- "fingerprint=<$REPLY>"
  ' apt

  [ "$status" -eq 0 ]
  [[ "$output" == *"no signal is planned"* ]]
  [[ "$output" == *"fingerprint=<>"* ]]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: a persistent automatic lock fails in the one native APT attempt" {
  export MOCK_KILL_ALLOW_TERM=1
  export MOCK_SUDO_ALLOW="kill,env"
  local fingerprint=$'unattended-upgrade\t4242\t0\t998877\tunattended-upgr\tapt-daily.service\t/usr/bin/unattended-upgrade'
  export APT_AUTOMATIC_FINGERPRINT="$fingerprint"

  run run_maintenance_zsh '
    _sys_step_applies() { [[ "$1" == "update-apt" ]]; }
    _sys_apt_plan_blocker() {
      REPLY="$APT_AUTOMATIC_FINGERPRINT"
    }
    _sys_update_preauthenticate() { return 0; }
    _sys_package_manager_busy() {
      print -r -- "unexpected-busy:$1" >> "$MAINT_PROBE_LOG"
      return 97
    }
    _sys_apt_minimal_steps_enabled() { return 0; }
    _sys_apt_kill_program() { REPLY="$TEST_MOCK_BIN/kill"; }
    _sys_apt_unattended_fingerprint() {
      REPLY="$APT_AUTOMATIC_FINGERPRINT"
    }
    _sys_apt_unattended_fingerprint_matches() {
      [[ "$1" == "$APT_AUTOMATIC_FINGERPRINT" ]]
    }
    _sys_wait_for_package_manager() {
      print -r -- "unexpected-wait:$1" >> "$MAINT_MUTATION_LOG"
      return 97
    }
    _sys_package_lock_pause() {
      print -r -- "unexpected-pause:$1" >> "$MAINT_MUTATION_LOG"
      return 97
    }
    sleep() {
      print -r -- "unexpected-sleep:$*" >> "$MAINT_MUTATION_LOG"
      return 97
    }
    _sys_apt_dpkg_state_clean() {
      print -r -- "dpkg-clean" >> "$MAINT_MUTATION_LOG"
    }

    update-system --yes --safe-only
  ' apt

  [ "$status" -eq 1 ]
  [ "$(cat "$MAINT_SIGNAL_LOG")" = "kill -s TERM -- 4242" ]
  if grep -q '^unexpected-busy:' "$MAINT_PROBE_LOG"; then
    return 1
  fi
  local apt_update_call
  apt_update_call=$(expected_apt_call update)
  [ "$(cat "$MAINT_MUTATION_LOG")" = \
    "dpkg-clean"$'\n'"$apt_update_call"$'\n'"dpkg-clean" ]
  [ "$(wc -l < "$MOCK_SUDO_LOG")" -eq 2 ]
  grep -Fxq -- \
    "sudo -n $TEST_MOCK_BIN/kill -s TERM -- 4242" "$MOCK_SUDO_LOG"
  grep -Fxq -- \
    "$(expected_sudo_apt_call update)" \
    "$MOCK_SUDO_LOG"
  [[ "$output" == *"APT index update failed"* ]]
  [[ "$output" == *"System update failed: the only step failed."* ]]
  [[ "$output" != *"completed with partial failures"* ]]
  [[ "$output" != *"waiting"* ]]
  [[ "$output" != *"Retrying"* ]]
  [ ! -s "$MAINT_NETWORK_LOG" ]
  [ ! -s "$MAINT_SHELL_LOG" ]
}

@test "sys maintenance: an owner identity race skips TERM but still runs APT" {
  export MOCK_APT_MUTATIONS_SUCCEED=1
  export MOCK_SUDO_ALLOW="apt-get,env"
  local fingerprint=$'unattended-upgrade\t4242\t0\t998877\tunattended-upgr\tapt-daily.service\t/usr/bin/unattended-upgrade'
  export APT_AUTOMATIC_FINGERPRINT="$fingerprint"

  run run_maintenance_zsh '
    typeset -i identity_checks=0
    _sys_step_applies() { [[ "$1" == "update-apt" ]]; }
    _sys_apt_plan_blocker() {
      REPLY="$APT_AUTOMATIC_FINGERPRINT"
    }
    _sys_update_preauthenticate() { return 0; }
    _sys_package_manager_busy() {
      print -r -- "unexpected-busy:$1" >> "$MAINT_PROBE_LOG"
      return 97
    }
    _sys_apt_minimal_steps_enabled() { return 0; }
    _sys_apt_kill_program() { REPLY="$TEST_MOCK_BIN/kill"; }
    _sys_apt_unattended_fingerprint_matches() {
      (( ++identity_checks ))
      print -r -- "identity:$identity_checks" >> "$MAINT_PROBE_LOG"
      (( identity_checks == 1 ))
    }
    _sys_apt_dpkg_state_clean() {
      print -r -- "dpkg-clean" >> "$MAINT_MUTATION_LOG"
    }
    _sys_wait_for_package_manager() {
      print -r -- "unexpected-wait:$1" >> "$MAINT_MUTATION_LOG"
      return 97
    }
    sleep() {
      print -r -- "unexpected-sleep:$*" >> "$MAINT_MUTATION_LOG"
      return 97
    }

    update-system --yes --safe-only
  ' apt

  [ "$status" -eq 0 ]
  [ "$(grep -c '^identity:' "$MAINT_PROBE_LOG")" -eq 2 ]
  if grep -q '^unexpected-busy:' "$MAINT_PROBE_LOG"; then
    return 1
  fi
  local expected_apt_log="dpkg-clean"
  expected_apt_log+=$'\n'
  expected_apt_log+="$(expected_apt_call update)"
  expected_apt_log+=$'\n'
  expected_apt_log+="$(expected_apt_call full-upgrade -y)"
  expected_apt_log+=$'\n'
  expected_apt_log+="$(expected_apt_call autoremove -y)"
  expected_apt_log+=$'\ndpkg-clean'
  [ "$(cat "$MAINT_MUTATION_LOG")" = \
    "$expected_apt_log" ]
  [ "$(wc -l < "$MOCK_SUDO_LOG")" -eq 3 ]
  if grep -Fq -- ' kill ' "$MOCK_SUDO_LOG"; then
    return 1
  fi
  [[ "$output" == *"no signal was sent"* ]]
  [[ "$output" == *"System update completed successfully"* ]]
  [[ "$output" != *"waiting"* ]]
  [[ "$output" != *"Retrying"* ]]
  [ ! -s "$MAINT_SIGNAL_LOG" ]
  [ ! -s "$MAINT_NETWORK_LOG" ]
  [ ! -s "$MAINT_SHELL_LOG" ]
}

@test "sys maintenance: uncertain dpkg state blocks the owned APT transaction" {
  run run_maintenance_zsh '
    _sys_package_manager_busy() { return 1; }
    _sys_apt_dpkg_state_clean() {
      print -r -- "dpkg-clean" >> "$MAINT_MUTATION_LOG"
      _sys_error "dpkg reports an incomplete package state."
      return 1
    }

    _sys_apt_prepare_transaction
  ' apt

  [ "$status" -eq 1 ]
  [ "$(cat "$MAINT_MUTATION_LOG")" = "dpkg-clean" ]
  [[ "$output" == *"incomplete package state"* ]]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: dirty trusted dpkg audit precedes takeover signaling" {
  skip_on_darwin "APT, dpkg, and unattended-upgrade exist only on Debian-based Linux"
  export APT_CONFIG="$TEST_TEMP_DIR/secret-dpkg.conf"
  export HTTP_PROXY="http://dpkg-secret.example.invalid:8080"
  local hostile_bin="$TEST_TEMP_DIR/hostile-dpkg-tools"
  local hostile_log="$TEST_TEMP_DIR/hostile-dpkg-tools.log"
  mkdir -p "$hostile_bin"
  : > "$hostile_log"
  export HOSTILE_DPKG_TOOL_LOG="$hostile_log"
  local hostile_tool
  for hostile_tool in cat dpkg env head timeout; do
    cat <<'EOF' > "$hostile_bin/$hostile_tool"
#!/usr/bin/env bash
printf '%s\n' "${0##*/}" >> "$HOSTILE_DPKG_TOOL_LOG"
exit 0
EOF
    chmod +x "$hostile_bin/$hostile_tool"
  done

  cat <<'EOF' > "$TEST_MOCK_BIN/dpkg"
#!/usr/bin/env bash
if IFS= read -r unexpected_input; then
  printf 'dpkg-unexpected-stdin:%s\n' "$unexpected_input" \
    >> "$MAINT_MUTATION_LOG"
  exit 98
fi
if [[ -n "${APT_CONFIG+x}" \
  || -n "${HTTP_PROXY+x}" ]] \
  || /usr/bin/env | /usr/bin/grep -q '^BASH_FUNC_'; then
  printf '%s\n' 'dpkg-unsafe-environment' \
    >> "$MAINT_MUTATION_LOG"
  exit 98
fi
[[ "${1:-}" == "--audit" && $# -eq 1 ]] || exit 97
printf '%s\n' 'zdx-example is only half-configured'
exit 0
EOF
  chmod +x "$TEST_MOCK_BIN/dpkg"

  local fingerprint=$'unattended-upgrade\t4242\t0\t998877\tunattended-upgr\tapt-daily-upgrade.service\t/usr/bin/unattended-upgrade'
  export APT_AUTOMATIC_FINGERPRINT="$fingerprint"
  run run_maintenance_zsh '
    PATH="'$hostile_bin':$PATH"
    env() {
      print -r -- "hostile-env-function" >> "$HOSTILE_DPKG_TOOL_LOG"
      return 0
    }
    dpkg() {
      print -r -- "hostile-dpkg-function" >> "$HOSTILE_DPKG_TOOL_LOG"
      return 0
    }
    _sys_apt_unattended_fingerprint_matches() {
      print -r -- "unexpected-fingerprint-recheck" \
        >> "$MAINT_MUTATION_LOG"
      return 0
    }
    _sys_apt_request_automatic_yield() {
      print -r -- "unexpected-signal-request" \
        >> "$MAINT_MUTATION_LOG"
      return 0
    }
    _sys_apt_prepare_transaction "$APT_AUTOMATIC_FINGERPRINT" \
      <<< "untrusted-dpkg-input"
  ' apt

  [ "$status" -eq 1 ]
  [[ "$output" == *"incomplete package state"* ]]
  [ "$(cat "$APT_ENV_LOG")" = "$(expected_dpkg_audit_call)" ]
  [ ! -s "$MAINT_MUTATION_LOG" ]
  [ ! -s "$HOSTILE_DPKG_TOOL_LOG" ]
  [[ "$output" != *"dpkg-secret"* ]]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: APT audits dpkg again after the completed transaction" {
  export MOCK_APT_MUTATIONS_SUCCEED=1
  export MOCK_SUDO_ALLOW="true,__validate__,env"

  run run_maintenance_zsh '
    typeset -gi apt_audit_checks=0
    _sys_apt_plan_blocker() { REPLY=""; }
    _sys_apt_dpkg_state_clean() {
      (( ++apt_audit_checks ))
      if (( apt_audit_checks == 1 )); then
        (( $# == 0 )) || return 97
      else
        [[ $# == 1 && "$1" == after ]] || return 97
      fi
      print -r -- "audit:$apt_audit_checks" >> "$MAINT_MUTATION_LOG"
    }
    _sys_apt_report_reboot_requirement() {
      print -r -- "reboot-report" >> "$MAINT_MUTATION_LOG"
    }
    update-apt --yes
  ' apt

  [ "$status" -eq 0 ]
  local expected_mutations=$'audit:1\n'
  expected_mutations+="$(expected_apt_call update)"
  expected_mutations+=$'\n'
  expected_mutations+="$(expected_apt_call full-upgrade -y)"
  expected_mutations+=$'\n'
  expected_mutations+="$(expected_apt_call autoremove -y)"
  expected_mutations+=$'\naudit:2\nreboot-report'
  [ "$(cat "$MAINT_MUTATION_LOG")" = "$expected_mutations" ]
  [ "$(grep -c '^audit:' "$MAINT_MUTATION_LOG")" -eq 2 ]
  [[ "$output" == *"APT update plan completed"* ]]
  [ ! -s "$MAINT_SIGNAL_LOG" ]
  [ ! -s "$MAINT_NETWORK_LOG" ]
  [ ! -s "$MAINT_SHELL_LOG" ]
}

@test "sys maintenance: failed post-transaction dpkg audit is visible and nonzero" {
  export MOCK_APT_MUTATIONS_SUCCEED=1
  export MOCK_SUDO_ALLOW="true,__validate__,env"

  run run_maintenance_zsh '
    typeset -gi apt_audit_checks=0
    _sys_apt_plan_blocker() { REPLY=""; }
    _sys_apt_dpkg_state_clean() {
      (( ++apt_audit_checks ))
      if (( apt_audit_checks == 1 )); then
        (( $# == 0 )) || return 97
      else
        [[ $# == 1 && "$1" == after ]] || return 97
      fi
      print -r -- "audit:$apt_audit_checks" >> "$MAINT_MUTATION_LOG"
      if (( apt_audit_checks == 2 )); then
        _sys_error "Post-transaction dpkg audit failed."
        return 1
      fi
    }
    _sys_apt_report_reboot_requirement() {
      print -r -- "unexpected-reboot-report" >> "$MAINT_MUTATION_LOG"
      return 97
    }
    update-apt --yes
  ' apt

  [ "$status" -eq 1 ]
  [ "$(grep -c '^audit:' "$MAINT_MUTATION_LOG")" -eq 2 ]
  grep -Fxq -- "$(expected_apt_call update)" "$MAINT_MUTATION_LOG"
  grep -Fxq -- "$(expected_apt_call full-upgrade -y)" \
    "$MAINT_MUTATION_LOG"
  grep -Fxq -- "$(expected_apt_call autoremove -y)" \
    "$MAINT_MUTATION_LOG"
  [[ "$output" == *"Post-transaction dpkg audit failed"* ]]
  [[ "$output" != *"APT update plan completed"* ]]
  if grep -q '^unexpected-reboot-report$' "$MAINT_MUTATION_LOG"; then
    return 1
  fi
  [ ! -s "$MAINT_SIGNAL_LOG" ]
  [ ! -s "$MAINT_NETWORK_LOG" ]
  [ ! -s "$MAINT_SHELL_LOG" ]
}

@test "sys maintenance: every failed APT mutation still reaches the post-audit" {
  export MOCK_APT_MUTATIONS_SUCCEED=1
  export MOCK_SUDO_ALLOW="env"

  local failed_operation expected_mutations
  for failed_operation in update full-upgrade autoremove; do
    export MOCK_APT_FAIL_OPERATION="$failed_operation"
    : > "$MAINT_MUTATION_LOG"
    : > "$MOCK_SUDO_LOG"

    run run_maintenance_zsh '
      _SYS_PRIVILEGE_NONINTERACTIVE=1
      typeset -gi apt_audit_checks=0
      _sys_apt_plan_blocker() { REPLY=""; }
      _sys_apt_dpkg_state_clean() {
        (( ++apt_audit_checks ))
        print -r -- \
          "audit:$apt_audit_checks:${1:-before}" >> "$MAINT_MUTATION_LOG"
      }
      _sys_apt_report_reboot_requirement() {
        print -r -- "reboot-report" >> "$MAINT_MUTATION_LOG"
      }
      update-apt --yes
    ' apt

    [ "$status" -eq 1 ]
    expected_mutations=$'audit:1:before\n'
    expected_mutations+="$(expected_apt_call update)"
    if [[ "$failed_operation" != update ]]; then
      expected_mutations+=$'\n'
      expected_mutations+="$(expected_apt_call full-upgrade -y)"
    fi
    if [[ "$failed_operation" == autoremove ]]; then
      expected_mutations+=$'\n'
      expected_mutations+="$(expected_apt_call autoremove -y)"
    fi
    expected_mutations+=$'\naudit:2:after\nreboot-report'
    [ "$(cat "$MAINT_MUTATION_LOG")" = "$expected_mutations" ]
    [[ "$output" != *"APT update plan completed"* ]]
  done

  [ ! -s "$MAINT_SIGNAL_LOG" ]
  [ ! -s "$MAINT_NETWORK_LOG" ]
  [ ! -s "$MAINT_SHELL_LOG" ]
}

@test "sys maintenance: safe reboot-required marker produces an advisory only" {
  run run_maintenance_zsh '
    _sys_apt_reboot_required() { return 0; }
    _sys_apt_report_reboot_requirement
  ' apt

  [ "$status" -eq 0 ]
  [[ "$output" == *"Reboot"*"required"* \
    || "$output" == *"reboot"*"required"* ]]
  [ ! -s "$MAINT_MUTATION_LOG" ]
  assert_no_privilege_network_or_signal

  run run_maintenance_zsh '
    _sys_apt_reboot_required() { return 1; }
    _sys_apt_report_reboot_requirement
  ' apt

  [ "$status" -eq 0 ]
  [[ "$output" != *"Reboot"*"required"* ]]
  [[ "$output" != *"reboot"*"required"* ]]
  [ ! -s "$MAINT_MUTATION_LOG" ]
  assert_no_privilege_network_or_signal

  run run_maintenance_zsh '
    _sys_apt_reboot_required() { return 2; }
    _sys_apt_report_reboot_requirement
  ' apt

  [ "$status" -eq 0 ]
  [[ "$output" == *"could not be validated safely"* ]]
  [[ "$output" == *"unknown"* ]]
  [ ! -s "$MAINT_MUTATION_LOG" ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: reboot-required validates the opened marker identity" {
  local marker="$TEST_TEMP_DIR/reboot-required"
  local linked_marker="$TEST_TEMP_DIR/reboot-required-link"
  printf '%s\n' 'System restart required' > "$marker"
  chmod 644 "$marker"
  ln -s "$marker" "$linked_marker"
  export REBOOT_REQUIRED_FIXTURE="$marker"

  run run_maintenance_zsh '
    zmodload -F zsh/stat b:zstat || return 97
    zstat() {
      builtin zstat "$@" || return $?
      case "${2:-}" in
        before_state) before_state[uid]=0 ;;
        fd_state)     fd_state[uid]=0 ;;
        after_state)  after_state[uid]=0 ;;
      esac
    }
    _sys_apt_reboot_required_path() {
      REPLY="$REBOOT_REQUIRED_FIXTURE"
    }
    _sys_apt_reboot_required || return $?
    _sys_apt_report_reboot_requirement
  ' apt

  [ "$status" -eq 0 ]
  [[ "$output" == *"system reboot is required"* ]]
  [ ! -s "$MAINT_MUTATION_LOG" ]
  assert_no_privilege_network_or_signal

  export REBOOT_REQUIRED_FIXTURE="$linked_marker"
  run run_maintenance_zsh '
    _sys_apt_reboot_required_path() {
      REPLY="$REBOOT_REQUIRED_FIXTURE"
    }
    _sys_apt_reboot_required
  ' apt

  [ "$status" -eq 2 ]
  [ -L "$linked_marker" ]
  [ ! -s "$MAINT_MUTATION_LOG" ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: native package step applies only to supported backends" {
  local backend
  for backend in dnf pacman zypper apk softwareupdate; do
    run run_maintenance_zsh \
      "_sys_step_applies _sys_update_platform_packages" "$backend"

    [ "$status" -eq 0 ]
  done

  run run_maintenance_zsh \
    "_sys_step_applies _sys_update_platform_packages" apt

  [ "$status" -eq 1 ]

  # A shell function with the name of a backend is not a package manager. The
  # host can have the real one.
  rm -f "${TEST_MOCK_BIN:?}/zypper"
  run run_maintenance_zsh '
    path=("$TEST_MOCK_BIN")
    zypper() { print -r -- "zypper-function $*" >> "$MAINT_MUTATION_LOG"; }
    _sys_step_applies _sys_update_platform_packages && return 97
    _sys_update_platform_packages 1
  ' zypper

  [ "$status" -eq 1 ]
  [[ "$output" == *"The detected package backend is no longer available: zypper"* ]]
  [ ! -s "$MAINT_MUTATION_LOG" ]
  [ ! -s "$MAINT_PLATFORM_LOG" ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: a package manager that root does not own is blocked" {
  cp "$TEST_MOCK_BIN/pacman" "$TEST_MOCK_BIN/snap"
  chmod -- 0777 "$TEST_MOCK_BIN/pacman"
  local backend
  for backend in pacman zypper apk softwareupdate snap; do
    export MAINT_BACKEND="$backend"
    run run_maintenance_zsh '
      functions[_sys_update_resolve_trusted_program]="${functions[_maint_trusted_program]}"
      _sys_snap_ready() { return 0; }
      local -a step=(_sys_update_platform_packages 1)
      [[ "$MAINT_BACKEND" == snap ]] && step=(update-snap --yes)
      _sys_step_applies "${step[1]}" && print -r -- "applies"
      _sys_step_exec "${step[@]}"
      print -r -- "step:$?:${reply[1]}:${reply[2]}"
    ' "$backend"

    [ "$status" -eq 0 ]
    [[ "$output" == *"applies"* ]]
    [[ "$output" == *"The active $backend executable is not a trusted root-owned program."* ]]
    [[ "$output" == *"step:1:blocked:untrusted $backend executable"* ]]
  done
  [ ! -s "$MAINT_PLATFORM_LOG" ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: a Pacman listing that could not run never starts the update" {
  printf '#!/bin/sh\nexit 1\n' > "$TEST_TEMP_DIR/mktemp"
  chmod -- 755 "$TEST_TEMP_DIR/mktemp"
  local failure
  for failure in none reader watchdog; do
    export LISTING_FAILURE="$failure"
    : > "$MAINT_PLATFORM_LOG"
    [ "$failure" != watchdog ] || cp "$TEST_TEMP_DIR/mktemp" "$TEST_MOCK_BIN/mktemp"
    run run_maintenance_zsh '
      case "$LISTING_FAILURE" in
        reader)
          zmodload() { [[ "$*" != *zsh/datetime* ]] && builtin zmodload "$@"; }
          ;;
        watchdog)
          whence() { [[ "$*" != "-p -- "(timeout|gtimeout) ]] && builtin whence "$@"; }
          ;;
      esac
      _sys_resolve_privilege_prefix() { reply=(); }
      _sys_update_platform_packages 1
    ' pacman

    if [ "$failure" = none ]; then
      # The record of a listing that worked, for comparison.
      [ "$status" -eq 0 ]
      [ "$(cat "$MAINT_PLATFORM_LOG")" = $'pacman -Qu\npacman -Syu --noconfirm' ]
      continue
    fi
    [ "$status" -eq 1 ] || { printf '%s: %s\n' "$failure" "$output"; false; }
    [[ "$output" == *"Pacman could not calculate an update plan."* ]]
    ! grep -Fq -- -Syu "$MAINT_PLATFORM_LOG" || false
  done
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: root runs the program that PATH selects through a link and .." {
  local root="$TEST_TEMP_DIR/root" directory
  mkdir -p "$root/tools/v1" "$root/tools/bin" "$root/opt/bin"
  root=$(cd "$root" && pwd -P)
  ln -s "$root/tools/v1" "$root/opt/live"
  # The text opt/live/../bin reads as opt/bin, which holds another program.
  for directory in "$root/tools/bin" "$root/opt/bin"; do
    cp "$TEST_MOCK_BIN/pacman" "$directory/pacman"
  done
  export MAINT_ROOT="$root"
  run run_maintenance_zsh '
    zstat() {
      [[ "$2" == (program|directory)_state ]] || { builtin zstat "$@"; return; }
      set -A "$2" uid 0 mode 0
    }
    path=("$MAINT_ROOT/opt/live/../bin" $path)
    _maint_trusted_program pacman || return 91
    print -r -- "${REPLY#$MAINT_ROOT/}"
  ' pacman

  [ "$status" -eq 0 ]
  [ "$output" = tools/bin/pacman ]
}

@test "sys maintenance: native package mutation receives closed stdin" {
  run run_maintenance_zsh '
    _sys_run_with_timeout() {
      [[ "$1" == 60 \
        && "$2" == "$TEST_MOCK_BIN/pacman" \
        && "$3" == "-Qu" \
        && $# -eq 3 ]] || return 97
      print -r -- "zdx-example 1.0 -> 1.1"
      return 1
    }
    _sys_resolve_privilege_prefix() { reply=(_capture_native_stdin); }
    _capture_native_stdin() {
      local unexpected_input=""
      if IFS= read -r unexpected_input; then
        print -r -- "unexpected-input:$unexpected_input" \
          >> "$MAINT_MUTATION_LOG"
        return 97
      fi
      [[ "${(j: :)@}" == "$TEST_MOCK_BIN/pacman -Syu --noconfirm" ]] || return 97
      print -r -- "stdin:closed:pacman" >> "$MAINT_MUTATION_LOG"
    }

    _sys_update_platform_packages 1 <<< "untrusted-native-input"
  ' pacman

  [ "$status" -eq 0 ]
  [ "$(cat "$MAINT_MUTATION_LOG")" = "stdin:closed:pacman" ]
  [[ "$output" == *"Native pacman package update completed"* ]]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: Snap runs under its own name when it links to the snapd binary" {
  # One binary is the daemon or the client, depending on the name that runs it.
  local root="$TEST_TEMP_DIR/root"
  mkdir -p "$root/bin" "$root/lib/snapd"
  cat <<'EOF' > "$root/lib/snapd/snapd"
#!/usr/bin/env bash
printf '%s %s\n' "${0##*/}" "$*" >> "$MAINT_PLATFORM_LOG"
[[ "$*" != 'refresh --list' ]] \
  || printf '%s\n' 'Name Version Rev Size Publisher Notes' 'fixture 2.0 12 1MB fixture -'
EOF
  chmod -- 755 "$root/lib/snapd/snapd"
  ln -s ../lib/snapd/snapd "$root/bin/snap"
  root=$(cd "$root" && pwd -P)
  export MAINT_ROOT="$root" MAINT_FOREIGN="" MOCK_SUDO_ALLOW="__validate__,snap"
  local review='
    functions[_sys_update_resolve_trusted_program]="${functions[_maint_trusted_program]}"
    _sys_snap_ready() { return 0; }
    # Root owns everything but MAINT_FOREIGN.
    zstat() {
      [[ "$2" == (program|directory)_state ]] || { builtin zstat "$@"; return; }
      set -A "$2" uid 0 mode 0
      [[ "$3" != "$MAINT_FOREIGN" ]] || set -A "$2" uid 1000 mode 0
    }
    path=("$MAINT_ROOT/bin" $path)
    update-snap --yes
  '
  run run_maintenance_zsh "$review"
  [ "$status" -eq 0 ]
  [ "$(cat "$MAINT_PLATFORM_LOG")" = $'snap refresh --list\nsnap list --all\nsnap refresh' ]
  [[ "$output" == *"Privileged operation: "*"$root/bin/snap refresh"* ]]

  # Neither directory may belong to another user, and no third one may take
  # part in the way to the file.
  : > "$MAINT_PLATFORM_LOG"
  local foreign
  for foreign in "$root/bin" "$root/lib/snapd" detour; do
    export MAINT_FOREIGN="$foreign"
    if [[ "$foreign" == detour ]]; then
      ln -s ../lib/snapd/snapd "$root/lib/current"
      ln -sf ../lib/current "$root/bin/snap"
    fi
    run run_maintenance_zsh "$review"
    [ "$status" -eq 1 ]
    [[ "$output" == *"The active snap executable is not a trusted root-owned program."* ]]
    [ ! -s "$MAINT_PLATFORM_LOG" ]
  done
}

@test "sys maintenance: an interrupted native package preview stops the aggregate" {
  printf '#!/usr/bin/env bash\nprintf "pipx %%s\\n" "$*" >> "$MAINT_MUTATION_LOG"\n' \
    > "$TEST_MOCK_BIN/pipx"
  chmod +x "$TEST_MOCK_BIN/pipx"

  # DNF is interrupted in its version probe, its DNF4 preview and its DNF5
  # configuration probe.
  local row backend dnf_version code
  for row in dnf 'dnf|4.21.1' 'dnf|dnf5 version 5.2.13.1' \
    pacman zypper apk softwareupdate; do
    IFS='|' read -r backend dnf_version <<< "$row"
    for code in 130 143; do
      cat <<EOF > "$TEST_MOCK_BIN/$backend"
#!/usr/bin/env bash
if [[ -n "$dnf_version" && "\$*" == --version ]]; then
  printf '%s\n' '$dnf_version'
  exit 0
fi
exit $code
EOF
      run run_maintenance_zsh '
        _sys_dnf_resolve_trusted_program() {
          case "$1" in
            env) REPLY=/usr/bin/env ;;
            dnf) REPLY="$TEST_MOCK_BIN/dnf" ;;
            *) return 97 ;;
          esac
        }
        _sys_step_applies() {
          [[ "$1" == (_sys_update_platform_packages|update-pipx) ]]
        }
        _sys_update_preauthenticate() { REPLY=0; }
        update-system --yes
      ' "$backend"

      [ "$status" -eq "$code" ] || { printf '%s\n' "$row" "$output"; false; }
      [ ! -s "$MAINT_MUTATION_LOG" ]
    done
  done
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: a package list without end is a failed plan" {
  local row backend list_status message
  for row in "pacman|1|Pacman could not calculate an update plan." \
    "zypper|0|Zypper could not calculate an update plan." \
    "apk|0|APK could not calculate an update plan."; do
    IFS='|' read -r backend list_status message <<< "$row"
    export LIST_STATUS="$list_status"
    run run_maintenance_zsh '
      _sys_run_with_timeout() {
        repeat 80; do print -rn -- "${(l:65536::x:)}"; done
        return "$LIST_STATUS"
      }
      _sys_update_platform_packages 1
    ' "$backend"

    [ "$status" -eq 1 ] || { printf '%s\n' "$row" "${output:0:2000}"; false; }
    [[ "$output" == *"$message"* ]]
    [[ "$output" != *xxxx* && "$output" != *"no pending package records"* ]]
  done
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: Zypper's statuses above 100 keep their meaning" {
  cat <<'EOF' > "$TEST_MOCK_BIN/zypper"
#!/usr/bin/env bash
printf 'zypper %s\n' "$*" >> "$MAINT_PLATFORM_LOG"
case "$*" in
  '--non-interactive list-updates') exit "$MOCK_ZYPPER_LIST_STATUS" ;;
  '--non-interactive update -y') exit "$MOCK_ZYPPER_UPDATE_STATUS" ;;
esac
EOF
  export MOCK_SUDO_ALLOW=zypper

  # list status | update status | step status | outcome and detail | message
  local rows=(
    "100|102|0|done:zypper upgrade completed, reboot required|A system reboot is required to finish applying package updates."
    "106|103|0|done:zypper upgrade completed, patches remain|Zypper updated itself. Run this update again to install the remaining patches."
    "0|105|130|interrupted:|"
    "0|106|106|failed:|Zypper skipped a repository that it could not refresh, so this update is incomplete. Check it with: zypper refresh"
    "0|107|107|failed:|Zypper installed the updates, but a package script failed. See /var/log/zypp/history."
    "0|8|8|failed:|The zypper package update failed."
    "105|0|130|interrupted:|"
  )
  local row list_status update_status step_status result message
  for row in "${rows[@]}"; do
    IFS='|' read -r list_status update_status step_status result message <<< "$row"
    export MOCK_ZYPPER_LIST_STATUS="$list_status"
    export MOCK_ZYPPER_UPDATE_STATUS="$update_status"
    : > "$MAINT_PLATFORM_LOG"
    run run_maintenance_zsh '
      _sys_step_exec _sys_update_platform_packages 1
      print -r -- "step:$?:${reply[1]}:${reply[2]}"
    ' zypper

    [ "$status" -eq 0 ]
    [[ "$output" == *"step:$step_status:$result"* ]] \
      || { printf '%s\n' "$row" "$output"; false; }
    [[ "$output" == *"$message"* ]]
    if (( list_status == 105 )); then
      [ "$(cat "$MAINT_PLATFORM_LOG")" = "zypper --non-interactive list-updates" ]
    fi
    if (( list_status == 106 )); then
      [[ "$output" == *"Zypper skipped a repository that it could not read; the records below are incomplete."* ]]
    else
      [[ "$output" != *"records below are incomplete"* ]]
    fi
  done
}

@test "sys maintenance: DNF version parsing accepts only canonical major records" {
  export DNF_VERSION_RECORD="4.21.1"
  run run_maintenance_zsh '
    _sys_dnf_resolve_trusted_program() {
      [[ "$1" == "env" ]] || return 97
      REPLY="/usr/bin/env"
    }
    _sys_run_bounded_probe() { print -r -- "$DNF_VERSION_RECORD"; }
    _sys_dnf_major_version /usr/bin/dnf || return $?
    [[ "${(j: :)reply}" == "4 21 1" ]] || return 97
    print -r -- "$REPLY"
  ' dnf
  [ "$status" -eq 0 ]
  [ "$output" = "4" ]

  export DNF_VERSION_RECORD="dnf5 version 5.2.13.1"
  run run_maintenance_zsh '
    _sys_dnf_resolve_trusted_program() {
      [[ "$1" == "env" ]] || return 97
      REPLY="/usr/bin/env"
    }
    _sys_run_bounded_probe() { print -r -- "$DNF_VERSION_RECORD"; }
    _sys_dnf_major_version /usr/bin/dnf5 || return $?
    [[ "${(j: :)reply}" == "5 2 13 1" ]] || return 97
    print -r -- "$REPLY"
  ' dnf
  [ "$status" -eq 0 ]
  [ "$output" = "5" ]

  local invalid_version
  for invalid_version in \
    "5.2.13.1" \
    "dnf5 version 4.21.1" \
    "dnf5 version 5" \
    "DNF5 version 5.2.13" \
    "4.21.1 trailing" \
    "4.21.1.0" \
    "dnf5 version 5.2.13.1 trailing" \
    "6.0"; do
    export DNF_VERSION_RECORD="$invalid_version"
    run run_maintenance_zsh '
      _sys_dnf_resolve_trusted_program() {
        [[ "$1" == "env" ]] || return 97
        REPLY="/usr/bin/env"
      }
      _sys_run_bounded_probe() { print -r -- "$DNF_VERSION_RECORD"; }
      _sys_dnf_major_version /usr/bin/dnf
    ' dnf
    [ "$status" -eq 1 ]
  done

  assert_no_privilege_network_or_signal
}

@test "sys maintenance: DNF env resolver rejects non-root or writable programs" {
  export DNF_TEST_PROGRAM_UID=0
  export DNF_TEST_PROGRAM_MODE=33261
  run run_maintenance_zsh '
    zstat() {
      [[ "$1" == "-H" && $# -eq 3 ]] || return 97
      set -A "$2" \
        uid "$DNF_TEST_PROGRAM_UID" mode "$DNF_TEST_PROGRAM_MODE"
    }
    _sys_dnf_resolve_trusted_program env || return $?
    print -r -- "$REPLY"
  ' dnf
  [ "$status" -eq 0 ]
  [[ "$output" == /*/env ]]

  export DNF_TEST_PROGRAM_UID=1
  run run_maintenance_zsh '
    zstat() {
      set -A "$2" \
        uid "$DNF_TEST_PROGRAM_UID" mode "$DNF_TEST_PROGRAM_MODE"
    }
    _sys_dnf_resolve_trusted_program env
  ' dnf
  [ "$status" -eq 1 ]

  export DNF_TEST_PROGRAM_UID=0
  export DNF_TEST_PROGRAM_MODE=33279
  run run_maintenance_zsh '
    zstat() {
      set -A "$2" \
        uid "$DNF_TEST_PROGRAM_UID" mode "$DNF_TEST_PROGRAM_MODE"
    }
    _sys_dnf_resolve_trusted_program env
  ' dnf
  [ "$status" -eq 1 ]

  run run_maintenance_zsh '_sys_dnf_resolve_trusted_program printf' dnf
  [ "$status" -eq 2 ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: DNF probes use the exact clean environment argv" {
  run run_maintenance_zsh '
    _sys_dnf_resolve_trusted_program() {
      [[ "$1" == "env" ]] || return 97
      REPLY="/usr/bin/env"
    }
    _sys_run_bounded_probe() {
      print -r -- "${(j:|:)@}" >> "$MAINT_PROBE_LOG"
      case "${@[-1]}" in
        --version) print -r -- "dnf5 version 5.2.13.1" ;;
        --dump-main-config)
          printf "%s\n" \
            "persistdir = /var/lib/dnf" \
            "installroot = /" \
            "skip_system_repo_lock = False"
          ;;
        *) return 97 ;;
      esac
    }

    _sys_dnf_major_version /usr/bin/dnf5 || return $?
    [[ "$REPLY" == 5 ]] || return 97
    _sys_dnf5_persistdir /usr/bin/dnf5 || return $?
    [[ "$REPLY" == "/var/lib/dnf" ]] || return 97
  ' dnf

  [ "$status" -eq 0 ]
  local clean_environment="-i|HOME=/nonexistent"
  clean_environment+="|XDG_CACHE_HOME=/nonexistent"
  clean_environment+="|XDG_CONFIG_HOME=/nonexistent"
  clean_environment+="|XDG_DATA_HOME=/nonexistent"
  clean_environment+="|LC_ALL=C|PATH=/usr/sbin:/usr/bin:/sbin:/bin"
  clean_environment+="|TERM=dumb|DNF5_FORCE_INTERACTIVE=0"
  clean_environment+="|PYTHONNOUSERSITE=1"
  local expected_probe_log="10|16384|/usr/bin/env|$clean_environment"
  expected_probe_log+="|/usr/bin/dnf5|--version"
  expected_probe_log+=$'\n'
  expected_probe_log+="10|262144|/usr/bin/env|$clean_environment"
  expected_probe_log+="|/usr/bin/dnf5|--dump-main-config"
  [ "$(cat "$MAINT_PROBE_LOG")" = "$expected_probe_log" ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: DNF probes do not inherit hostile shell or plugin state" {
  local hostile_hook="$TEST_TEMP_DIR/dnf-hostile-hook.bash"
  local hostile_marker="$TEST_TEMP_DIR/dnf-hostile-executed"
  printf ': > %q\n' "$hostile_marker" > "$hostile_hook"
  export BASH_ENV="$hostile_hook"
  export ENV="$hostile_hook"
  export ZDOTDIR="$TEST_TEMP_DIR/hostile-zdotdir"
  export PYTHONPATH="$TEST_TEMP_DIR/hostile-python"
  export PYTHONUSERBASE="$TEST_TEMP_DIR/hostile-python-user"
  export DNF5_PLUGIN_PATH="$TEST_TEMP_DIR/hostile-dnf5-plugins"
  export LIBDNF5_PLUGINS_CONFIG_DIR="$TEST_TEMP_DIR/hostile-dnf5-config"
  export http_proxy="https://probe-proxy-secret.invalid:8443"
  export FTP_PROXY="ftp://probe-ftp-secret.invalid:2121"
  export DNF5_FORCE_INTERACTIVE=1
  export PYTHONNOUSERSITE=0
  hostile_dnf_function() {
    : > "$hostile_marker"
  }
  export -f hostile_dnf_function

  cat <<'EOF' > "$TEST_MOCK_BIN/dnf5-clean-env"
#!/usr/bin/env bash
set -u

audit_log="${0%/*}/dnf-clean-env.log"
{
  printf 'call=%s\n' "${1:-}"
  /usr/bin/env | /usr/bin/sort
  if declare -F hostile_dnf_function >/dev/null; then
    printf '%s\n' 'inherited-function=hostile_dnf_function'
    hostile_dnf_function
  fi
} >> "$audit_log"

case "${1:-}" in
  --version)
    printf '%s\n' 'dnf5 version 5.2.13.1'
    ;;
  --dump-main-config)
    printf '%s\n' \
      'persistdir = /var/lib/dnf' \
      'installroot = /' \
      'skip_system_repo_lock = False'
    ;;
  *) exit 97 ;;
esac
EOF
  chmod +x "$TEST_MOCK_BIN/dnf5-clean-env"

  run run_maintenance_zsh '
    _sys_dnf_resolve_trusted_program() {
      [[ "$1" == "env" ]] || return 97
      REPLY="/usr/bin/env"
    }
    _sys_dnf_major_version "$TEST_MOCK_BIN/dnf5-clean-env" || return $?
    [[ "$REPLY" == 5 ]] || return 97
    _sys_dnf5_persistdir "$TEST_MOCK_BIN/dnf5-clean-env" || return $?
    print -r -- "$REPLY"
  ' dnf

  [ "$status" -eq 0 ]
  [ "$output" = "/var/lib/dnf" ]
  [ ! -e "$hostile_marker" ]
  local environment_log="$TEST_MOCK_BIN/dnf-clean-env.log"
  [ "$(grep -c '^call=' "$environment_log")" -eq 2 ]
  local expected_environment
  for expected_environment in \
    HOME=/nonexistent \
    XDG_CACHE_HOME=/nonexistent \
    XDG_CONFIG_HOME=/nonexistent \
    XDG_DATA_HOME=/nonexistent \
    LC_ALL=C \
    PATH=/usr/sbin:/usr/bin:/sbin:/bin \
    TERM=dumb \
    DNF5_FORCE_INTERACTIVE=0 \
    PYTHONNOUSERSITE=1; do
    [ "$(grep -Fxc -- "$expected_environment" "$environment_log")" -eq 2 ]
  done
  local hostile_name
  for hostile_name in \
    BASH_ENV ENV ZDOTDIR PYTHONPATH PYTHONUSERBASE DNF5_PLUGIN_PATH \
    LIBDNF5_PLUGINS_CONFIG_DIR http_proxy FTP_PROXY; do
    if grep -Fq -- "$hostile_name=" "$environment_log"; then
      return 1
    fi
  done
  ! grep -Fq -- 'inherited-function=' "$environment_log" || false
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: DNF5 freezes one unambiguous system-root configuration" {
  export DNF_CONFIG_RECORD=$'persistdir = /var/lib/dnf\ninstallroot = /\nskip_system_repo_lock = False'
  run run_maintenance_zsh '
    _sys_dnf_resolve_trusted_program() {
      [[ "$1" == "env" ]] || return 97
      REPLY="/usr/bin/env"
    }
    _sys_run_bounded_probe() { print -r -- "$DNF_CONFIG_RECORD"; }
    _sys_dnf5_persistdir /usr/bin/dnf5 || return $?
    [[ "${(j:|:)reply}" == "/var/lib/dnf|1" ]] || return 97
    print -r -- "$REPLY"
  ' dnf

  [ "$status" -eq 0 ]
  [ "$output" = "/var/lib/dnf" ]

  export DNF_CONFIG_RECORD=$'persistdir = /var/lib/dnf\ninstallroot = /'
  run run_maintenance_zsh '
    _sys_dnf_resolve_trusted_program() {
      [[ "$1" == "env" ]] || return 97
      REPLY="/usr/bin/env"
    }
    _sys_run_bounded_probe() { print -r -- "$DNF_CONFIG_RECORD"; }
    _sys_dnf5_persistdir /usr/bin/dnf5 || return $?
    [[ "$REPLY" == "/var/lib/dnf" \
      && "${(j:|:)reply}" == "/var/lib/dnf|0" ]] || return 97
  ' dnf
  [ "$status" -eq 0 ]

  local invalid_config
  for invalid_config in \
    $'persistdir = /var/lib/dnf\npersistdir = /var/cache/dnf\ninstallroot = /\nskip_system_repo_lock = False' \
    $'persistdir = /var/lib/dnf\ninstallroot = /\ninstallroot = /\nskip_system_repo_lock = False' \
    $'persistdir = /var/lib/dnf\ninstallroot = /\nskip_system_repo_lock = False\nskip_system_repo_lock = True' \
    $'installroot = /\nskip_system_repo_lock = False' \
    $'persistdir = /var/lib/dnf\nskip_system_repo_lock = False' \
    $'persistdir = /var/lib/dnf\ninstallroot = /srv/chroot\nskip_system_repo_lock = False' \
    $'persistdir = var/lib/dnf\ninstallroot = /\nskip_system_repo_lock = False' \
    $'persistdir = /\ninstallroot = /\nskip_system_repo_lock = False' \
    $'persistdir = /var/lib/../lib/dnf\ninstallroot = /\nskip_system_repo_lock = False' \
    $'persistdir = /var/lib/dnf\ninstallroot = /\nskip_system_repo_lock = maybe'; do
    export DNF_CONFIG_RECORD="$invalid_config"
    run run_maintenance_zsh '
      _sys_dnf_resolve_trusted_program() {
        [[ "$1" == "env" ]] || return 97
        REPLY="/usr/bin/env"
      }
      _sys_run_bounded_probe() { print -r -- "$DNF_CONFIG_RECORD"; }
      _sys_dnf5_persistdir /usr/bin/dnf5
    ' dnf
    [ "$status" -eq 1 ]
    [[ "$output" == *"could not be frozen safely"* ]]
  done

  assert_no_privilege_network_or_signal
}

@test "sys maintenance: DNF5 5.4 skips preview and dispatches one frozen guard" {
  run run_maintenance_zsh '
    typeset -i persistdir_calls=0 guard_calls=0 fallback_calls=0
    _sys_dnf_resolve_trusted_program() {
      [[ "$1" == "dnf" ]] || return 97
      REPLY="$TEST_MOCK_BIN/dnf"
    }
    _sys_dnf_major_version() {
      [[ "$1" == "$TEST_MOCK_BIN/dnf" ]] || return 97
      REPLY=5
      reply=(5 4 0 0)
    }
    _sys_dnf5_persistdir() {
      (( ++persistdir_calls ))
      print -r -- "persistdir:$persistdir_calls:$1" \
        >> "$MAINT_MUTATION_LOG"
      if (( persistdir_calls == 1 )); then
        REPLY="/var/lib/dnf"
      else
        REPLY="/tmp/changed"
      fi
      reply=("$REPLY" 1)
    }
    _sys_run_with_timeout() {
      print -r -- "unexpected-check-update:${(j: :)@}" \
        >> "$MAINT_MUTATION_LOG"
      return 97
    }
    _sys_resolve_privilege_prefix() { reply=(sudo -n); }
    _sys_dnf5_run_guarded() {
      (( ++guard_calls ))
      [[ "$1" == "sudo -n " \
        && "$2" == "$TEST_MOCK_BIN/dnf" \
        && "$3" == "/var/lib/dnf" \
        && "$4" == "sudo" \
        && "$5" == "-n" \
        && $# -eq 5 ]] || return 97
      print -r -- "guard:$guard_calls:$2:$3:$4:$5" \
        >> "$MAINT_MUTATION_LOG"
    }
    _sys_dnf5_run_without_system_lock() {
      (( ++fallback_calls ))
      print -r -- "unexpected-fallback:$fallback_calls:${(j: :)@}" \
        >> "$MAINT_MUTATION_LOG"
      return 97
    }

    _sys_update_platform_packages 1
  ' dnf

  [ "$status" -eq 0 ]
  local expected_dispatch="persistdir:1:$TEST_MOCK_BIN/dnf"
  expected_dispatch+=$'\n'
  expected_dispatch+="guard:1:$TEST_MOCK_BIN/dnf:/var/lib/dnf:sudo:-n"
  [ "$(cat "$MAINT_MUTATION_LOG")" = "$expected_dispatch" ]
  [ ! -s "$MAINT_PLATFORM_LOG" ]
  [[ "$output" == *"DNF5 candidate rendering is skipped"* ]]
  [[ "$output" == *"Native dnf package update completed"* ]]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: pre-5.4 DNF5 dispatches one sanitized fallback" {
  run run_maintenance_zsh '
    typeset -i persistdir_calls=0 fallback_calls=0 guard_calls=0
    _sys_dnf_resolve_trusted_program() {
      [[ "$1" == "dnf" ]] || return 97
      REPLY="$TEST_MOCK_BIN/dnf"
    }
    _sys_dnf_major_version() {
      [[ "$1" == "$TEST_MOCK_BIN/dnf" ]] || return 97
      REPLY=5
      reply=(5 3 6 0)
    }
    _sys_dnf5_persistdir() {
      (( ++persistdir_calls ))
      REPLY="/var/lib/dnf"
      reply=("$REPLY" 0)
      print -r -- "persistdir:$persistdir_calls:$1" \
        >> "$MAINT_MUTATION_LOG"
    }
    _sys_run_with_timeout() {
      print -r -- "unexpected-check-update:${(j: :)@}" \
        >> "$MAINT_MUTATION_LOG"
      return 97
    }
    _sys_resolve_privilege_prefix() { reply=(sudo -n); }
    _sys_dnf5_run_without_system_lock() {
      (( ++fallback_calls ))
      [[ "$1" == "sudo -n " \
        && "$2" == "$TEST_MOCK_BIN/dnf" \
        && "$3" == "/var/lib/dnf" \
        && "$4" == "sudo" \
        && "$5" == "-n" \
        && $# -eq 5 ]] || return 97
      print -r -- "fallback:$fallback_calls:$2:$3:$4:$5" \
        >> "$MAINT_MUTATION_LOG"
    }
    _sys_dnf5_run_guarded() {
      (( ++guard_calls ))
      print -r -- "unexpected-guard:$guard_calls:${(j: :)@}" \
        >> "$MAINT_MUTATION_LOG"
      return 97
    }

    _sys_update_platform_packages 1
  ' dnf

  [ "$status" -eq 0 ]
  local expected_dispatch="persistdir:1:$TEST_MOCK_BIN/dnf"
  expected_dispatch+=$'\n'
  expected_dispatch+="fallback:1:$TEST_MOCK_BIN/dnf:/var/lib/dnf:sudo:-n"
  [ "$(cat "$MAINT_MUTATION_LOG")" = "$expected_dispatch" ]
  [ ! -s "$MAINT_PLATFORM_LOG" ]
  [[ "$output" == *"pre-5.4 DNF5"* ]]
  [[ "$output" == *"Native dnf package update completed"* ]]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: DNF5 5.1 skips config and mutates once without persistdir" {
  run run_maintenance_zsh '
    typeset -i capture_calls=0
    unset http_proxy https_proxy ftp_proxy no_proxy all_proxy
    unset HTTP_PROXY HTTPS_PROXY FTP_PROXY NO_PROXY ALL_PROXY
    _sys_dnf_resolve_trusted_program() {
      case "$1" in
        dnf) REPLY="$TEST_MOCK_BIN/dnf" ;;
        zsh) REPLY="/usr/bin/zsh" ;;
        env) REPLY="/usr/bin/env" ;;
        *) return 97 ;;
      esac
    }
    _sys_dnf_major_version() {
      [[ "$1" == "$TEST_MOCK_BIN/dnf" ]] || return 97
      REPLY=5
      reply=(5 1 17 0)
    }
    _sys_dnf5_persistdir() {
      print -r -- "unexpected-config-probe:$*" >> "$MAINT_MUTATION_LOG"
      return 97
    }
    _sys_run_with_timeout() {
      print -r -- "unexpected-preview:${(j: :)@}" \
        >> "$MAINT_MUTATION_LOG"
      return 97
    }
    _sys_dnf5_run_guarded() {
      print -r -- "unexpected-guard:${(j: :)@}" \
        >> "$MAINT_MUTATION_LOG"
      return 97
    }
    _sys_resolve_privilege_prefix() { reply=(_capture_early_dnf5); }
    _capture_early_dnf5() {
      (( ++capture_calls ))
      [[ $# -eq 20 \
        && "$1" == "/usr/bin/env" \
        && "$2" == "-i" \
        && "$3" == "HOME=/nonexistent" \
        && "$4" == "XDG_CACHE_HOME=/nonexistent" \
        && "$5" == "XDG_CONFIG_HOME=/nonexistent" \
        && "$6" == "XDG_DATA_HOME=/nonexistent" \
        && "$7" == "LC_ALL=C" \
        && "$8" == "PATH=/usr/sbin:/usr/bin:/sbin:/bin" \
        && "$9" == "TERM=dumb" \
        && "$10" == "DNF5_FORCE_INTERACTIVE=0" \
        && "$11" == "PYTHONNOUSERSITE=1" \
        && "$12" == "/usr/bin/zsh" \
        && "$13" == "-fc" \
        && "$15" == "zdx-dnf5-runner" \
        && "$16" == 0 \
        && -z "$17" \
        && -z "$18" \
        && "$19" == "$TEST_MOCK_BIN/dnf" \
        && "$20" == "/usr/bin/env" ]] || return 97
      local wrapper_source="$14"
      local dollar=\$
      [[ "$wrapper_source" == *"dnf_arguments=("*"--installroot=/"* \
        && "$wrapper_source" == *"[[ -n \"${dollar}persistdir\" ]]"* \
        && "$wrapper_source" == *"dnf_arguments+=(\"--setopt=persistdir=${dollar}persistdir\")"* \
        && "$wrapper_source" == *"\"${dollar}env_program\" -i HOME=/nonexistent"* ]] \
        || return 97
      print -r -- "early-dnf5:$capture_calls:mode=$16:persistdir=<$18>" \
        >> "$MAINT_MUTATION_LOG"
    }

    _sys_update_platform_packages 1
  ' dnf

  [ "$status" -eq 0 ]
  [ "$(cat "$MAINT_MUTATION_LOG")" = \
    "early-dnf5:1:mode=0:persistdir=<>" ]
  [ ! -s "$MAINT_PLATFORM_LOG" ]
  [[ "$output" == *"does not depend on config dumping"* ]]
  [[ "$output" == *"Sanitized command:"*"--installroot=/ --assumeyes --refresh upgrade"* ]]
  [[ "$output" != *"--setopt=persistdir="* ]]
  [[ "$output" != *"--setopt=skip_system_repo_lock=True"* ]]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: DNF5 5.4 refuses a missing lock capability" {
  run run_maintenance_zsh '
    _sys_dnf_resolve_trusted_program() {
      [[ "$1" == "dnf" ]] || return 97
      REPLY="$TEST_MOCK_BIN/dnf"
    }
    _sys_dnf_major_version() {
      REPLY=5
      reply=(5 4 0 0)
    }
    _sys_dnf5_persistdir() {
      REPLY="/var/lib/dnf"
      reply=("$REPLY" 0)
    }
    _sys_run_with_timeout() {
      print -r -- "unexpected-preview:${(j: :)@}" \
        >> "$MAINT_MUTATION_LOG"
      return 97
    }
    _sys_dnf5_run_guarded() {
      print -r -- "unexpected-guard:${(j: :)@}" \
        >> "$MAINT_MUTATION_LOG"
      return 97
    }
    _sys_dnf5_run_without_system_lock() {
      print -r -- "unexpected-fallback:${(j: :)@}" \
        >> "$MAINT_MUTATION_LOG"
      return 97
    }

    _sys_update_platform_packages 1
  ' dnf

  [ "$status" -eq 1 ]
  [[ "$output" == *"did not expose its required"* ]]
  [ ! -s "$MAINT_MUTATION_LOG" ]
  [ ! -s "$MAINT_PLATFORM_LOG" ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: DNF5 wrapper drops hostile raw environment and secrets" {
  export HTTP_PROXY="https://caller-proxy-secret.invalid:8443"
  export FTP_PROXY="ftp://caller-ftp-secret.invalid:2121"
  export BASH_ENV="$TEST_TEMP_DIR/caller-bash-env-secret"
  export ENV="$TEST_TEMP_DIR/caller-env-secret"
  export ZDOTDIR="$TEST_TEMP_DIR/caller-zdotdir-secret"
  export PYTHONPATH="$TEST_TEMP_DIR/caller-python-secret"
  export DNF5_PLUGINS_DIR="$TEST_TEMP_DIR/caller-dnf-plugin-secret"
  dnf_raw_secret_hook() { return 97; }
  export -f dnf_raw_secret_hook

  run run_maintenance_zsh '
    _sys_dnf_resolve_trusted_program() {
      case "$1" in
        zsh) REPLY="/usr/bin/zsh" ;;
        env) REPLY="/usr/bin/env" ;;
        *) return 97 ;;
      esac
    }
    _capture_dnf5_fallback() {
      [[ $# -eq 20 \
        && "$1" == "/usr/bin/env" \
        && "$2" == "-i" \
        && "$3" == "HOME=/nonexistent" \
        && "$4" == "XDG_CACHE_HOME=/nonexistent" \
        && "$5" == "XDG_CONFIG_HOME=/nonexistent" \
        && "$6" == "XDG_DATA_HOME=/nonexistent" \
        && "$7" == "LC_ALL=C" \
        && "$8" == "PATH=/usr/sbin:/usr/bin:/sbin:/bin" \
        && "$9" == "TERM=dumb" \
        && "$10" == "DNF5_FORCE_INTERACTIVE=0" \
        && "$11" == "PYTHONNOUSERSITE=1" \
        && "$12" == "/usr/bin/zsh" \
        && "$13" == "-fc" \
        && "$15" == "zdx-dnf5-runner" \
        && "$16" == 0 \
        && -z "$17" \
        && "$18" == "/var/lib/dnf" \
        && "$19" == "/usr/bin/dnf5" \
        && "$20" == "/usr/bin/env" \
        && "${(j: :)@}" != *"caller-proxy-secret"* \
        && "${(j: :)@}" != *"caller-ftp-secret"* \
        && "${(j: :)@}" != *"dnf_raw_secret_hook"* ]] || return 97
      local wrapper_source="$14"
      local dollar=\$
      [[ "$wrapper_source" != *"caller-proxy-secret"* \
        && "$wrapper_source" != *"caller-ftp-secret"* \
        && "$wrapper_source" != *"dnf_raw_secret_hook"* \
        && "$wrapper_source" != *"http_proxy"* \
        && "$wrapper_source" != *"HTTP_PROXY"* \
        && "$wrapper_source" != *"BASH_FUNC"* \
        && "$wrapper_source" != *"BASH_ENV"* \
        && "$wrapper_source" != *"PYTHONPATH"* \
        && "$wrapper_source" != *"DNF5_PLUGINS_DIR"* \
        && "$wrapper_source" == *"env_program=\"${dollar}5\""* \
        && "$wrapper_source" == *"[[ -f \"${dollar}env_program\""* \
        && "$wrapper_source" == *"\"${dollar}env_program\" -i HOME=/nonexistent"* \
        && "$wrapper_source" == *"DNF5_FORCE_INTERACTIVE=0 PYTHONNOUSERSITE=1"* \
        && "$wrapper_source" == *"--installroot=/"*"--setopt=persistdir="*\
"--assumeyes --refresh upgrade"* \
        && "$wrapper_source" == *"</dev/null"* ]] || return 97
      print -r -- "fallback:ok" >> "$MAINT_MUTATION_LOG"
    }

    (( ! ${+functions[_sys_dnf_proxy_environment]} )) || return 97
    _sys_dnf5_run_without_system_lock \
      "sudo -n " "/usr/bin/dnf5" "/var/lib/dnf" _capture_dnf5_fallback
  ' dnf

  [ "$status" -eq 0 ]
  [ "$(cat "$MAINT_MUTATION_LOG")" = "fallback:ok" ]
  [[ "$output" == *"fixed DNF5 sanitized runner"* ]]
  [[ "$output" == *"env -i <fixed-system-environment>"* ]]
  [[ "$output" == *"--installroot=/ --setopt=persistdir=/var/lib/dnf"* ]]
  [[ "$output" != *"caller-proxy-secret"* ]]
  [[ "$output" != *"caller-ftp-secret"* ]]
  [[ "$output" != *"dnf_raw_secret_hook"* ]]
  [[ "$output" != *"caller-dnf-plugin-secret"* ]]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: DNF5 guard dispatch freezes wrapper and lock argv" {
  run run_maintenance_zsh '
    unset http_proxy https_proxy ftp_proxy no_proxy all_proxy
    unset HTTP_PROXY HTTPS_PROXY FTP_PROXY NO_PROXY ALL_PROXY
    export HTTPS_PROXY="https://guard-proxy-secret.invalid:8443"
    _sys_dnf_resolve_trusted_program() {
      case "$1" in
        zsh) REPLY="/usr/bin/zsh" ;;
        env) REPLY="/usr/bin/env" ;;
        *) return 97 ;;
      esac
    }
    _capture_dnf5_guard() {
      [[ $# -eq 20 \
        && "$1" == "/usr/bin/env" \
        && "$2" == "-i" \
        && "$3" == "HOME=/nonexistent" \
        && "$4" == "XDG_CACHE_HOME=/nonexistent" \
        && "$5" == "XDG_CONFIG_HOME=/nonexistent" \
        && "$6" == "XDG_DATA_HOME=/nonexistent" \
        && "$7" == "LC_ALL=C" \
        && "$8" == "PATH=/usr/sbin:/usr/bin:/sbin:/bin" \
        && "$9" == "TERM=dumb" \
        && "$10" == "DNF5_FORCE_INTERACTIVE=0" \
        && "$11" == "PYTHONNOUSERSITE=1" \
        && "$12" == "/usr/bin/zsh" \
        && "$13" == "-fc" \
        && "$15" == "zdx-dnf5-runner" \
        && "$16" == 1 \
        && "$17" == "/var/lib/dnf/system-repo.lock" \
        && "$18" == "/var/lib/dnf" \
        && "$19" == "/usr/bin/dnf5" \
        && "$20" == "/usr/bin/env" \
        && "$HTTPS_PROXY" == "https://guard-proxy-secret.invalid:8443" \
        && "${(j: :)@}" != *"guard-proxy-secret"* ]] \
        || return 97
      local wrapper_source="$14"
      local dollar=\$
      [[ "$wrapper_source" == *"zsystem flock -t 0"* \
        && "$wrapper_source" != *"zsystem flock -t 0."* \
        && "$wrapper_source" == *"local lock_mode=\"${dollar}1\" lock_path=\"${dollar}2\""* \
        && "$wrapper_source" == *"env_program=\"${dollar}5\""* \
        && "$wrapper_source" == *"\"${dollar}env_program\" -i HOME=/nonexistent"* \
        && "$wrapper_source" == *"--installroot=/"*"--setopt=persistdir="*\
"--setopt=skip_system_repo_lock=True"*"--assumeyes --refresh upgrade"* \
        && "$wrapper_source" == *"</dev/null"* \
        && "$wrapper_source" != *"guard-proxy-secret"* \
        && "$wrapper_source" != *"HTTP_PROXY"* \
        && "$wrapper_source" != *"--skip-file-locks"* ]] \
        || return 97
      print -r -- "wrapper:ok" >> "$MAINT_MUTATION_LOG"
    }

    _sys_dnf5_run_guarded \
      "sudo -n " "/usr/bin/dnf5" "/var/lib/dnf" _capture_dnf5_guard
  ' dnf

  [ "$status" -eq 0 ]
  [ "$(cat "$MAINT_MUTATION_LOG")" = "wrapper:ok" ]
  [[ "$output" == *"fixed DNF5 no-wait lock guard"* ]]
  [[ "$output" == *"--installroot=/ --setopt=persistdir=/var/lib/dnf"* ]]
  [[ "$output" != *"guard-proxy-secret"* ]]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: Darwin with Homebrew also dispatches softwareupdate" {
  export MOCK_SUDO_ALLOW="softwareupdate"

  run run_maintenance_zsh '
    _sys_step_applies _sys_update_platform_packages || exit
    _sys_update_platform_packages 1
  ' brew unavailable darwin

  [ "$status" -eq 0 ]
  [[ "$output" == *"Backend:"*"softwareupdate"* ]]
  [[ "$output" == *"macOS software updates installed: 1 update (ZDX Example-1.1)."* ]]
  [ "$(cat "$MAINT_PLATFORM_LOG")" = \
    $'softwareupdate --list\nsoftwareupdate --install --no-scan ZDX\\ Example-1.1' ]
  if (( EUID == 0 )); then
    [ ! -s "$MOCK_SUDO_LOG" ]
  else
    [ "$(cat "$MOCK_SUDO_LOG")" = \
      "sudo $TEST_MOCK_BIN/softwareupdate --install --no-scan ZDX\\ Example-1.1" ]
  fi
  [ "$(command -v softwareupdate)" = \
    "$TEST_MOCK_BIN/softwareupdate" ]
  [ "$(command -v sudo)" = "$TEST_MOCK_BIN/sudo" ]
  [ ! -s "$MAINT_MUTATION_LOG" ]
  [ ! -s "$MAINT_NETWORK_LOG" ]
  [ ! -s "$MAINT_SHELL_LOG" ]
  [ ! -s "$MAINT_SIGNAL_LOG" ]
}

@test "sys maintenance: softwareupdate lists and installs with the one validated program" {
  mkdir "$TEST_TEMP_DIR/validated"
  mv "$TEST_MOCK_BIN/softwareupdate" "$TEST_TEMP_DIR/validated/softwareupdate"
  # PATH finds another program under the same name.
  printf '#!/usr/bin/env bash\nprintf "unvalidated %%s\\n" "$*" >> "$MAINT_PLATFORM_LOG"\n' \
    > "$TEST_MOCK_BIN/softwareupdate"
  chmod +x "$TEST_MOCK_BIN/softwareupdate"
  export MOCK_SUDO_ALLOW="softwareupdate"

  run run_maintenance_zsh '
    _sys_update_resolve_trusted_program() {
      REPLY="$TEST_TEMP_DIR/validated/$1"
    }
    _sys_update_platform_packages 1
  ' brew unavailable darwin

  [ "$status" -eq 0 ] || { printf '%s\n' "$output" >&2; false; }
  [ "$(cat "$MAINT_PLATFORM_LOG")" = \
    $'softwareupdate --list\nsoftwareupdate --install --no-scan ZDX\\ Example-1.1' ]
}

@test "sys maintenance: softwareupdate with nothing listed is current without privilege" {
  export MOCK_SOFTWAREUPDATE_LIST=none
  export MOCK_SUDO_ALLOW="softwareupdate"

  run run_maintenance_zsh '
    _sys_step_exec _sys_update_platform_packages 1
    print -r -- "step:$?:${reply[1]}:${reply[2]}"
  ' brew unavailable darwin

  [ "$status" -eq 0 ]
  [[ "$output" == *"step:0:current:no software updates available"* ]]
  [ "$(cat "$MAINT_PLATFORM_LOG")" = "softwareupdate --list" ]
  [ ! -s "$MOCK_SUDO_LOG" ]
  [ ! -s "$MAINT_MUTATION_LOG" ]
}

@test "sys maintenance: pending restart and macOS updates are a warning, not a failure" {
  export MOCK_SOFTWAREUPDATE_LIST=restart-only
  export MOCK_SUDO_ALLOW="softwareupdate"

  run run_maintenance_zsh '
    _sys_step_exec _sys_update_platform_packages 1
    print -r -- "step:$?:${reply[1]}:${reply[2]}"
  ' brew unavailable darwin

  [ "$status" -eq 0 ]
  [[ "$output" == *"step:0:skipped:2 updates left for a restart (System Settings)"* ]]
  [[ "$output" == *"macOS Sequoia 15.1-24B83"*"⊘ skipped (macOS update)"* ]]
  [[ "$output" == *"ZDX Firmware-9.1"*"⊘ skipped (restart required)"* ]]
  [[ "$output" == *"⚠ Updates that need a restart were not installed: macOS Sequoia 15.1-24B83, ZDX Firmware-9.1."* ]]
  [[ "$output" == *"System Settings > General > Software Update, or run sudo softwareupdate --install --restart <label> yourself."* ]]
  [ "$(cat "$MAINT_PLATFORM_LOG")" = "softwareupdate --list" ]
  [ ! -s "$MOCK_SUDO_LOG" ]

  # The aggregate succeeds on a Mac whose only pending updates need a restart.
  : > "$MAINT_PLATFORM_LOG"
  run run_maintenance_zsh '
    _sys_step_applies() { [[ "$1" == "_sys_update_platform_packages" ]]; }
    _sys_update_preauthenticate() { REPLY=0; }
    update-system --yes
  ' brew unavailable darwin

  [ "$status" -eq 0 ]
  [[ "$output" == *"⊘ [1/1] Native packages — skipped: 2 updates left for a restart (System Settings)"* ]]
  [[ "$output" == *"Updates that need a restart were not installed"* ]]
  [[ "$output" != *"failed"* ]]
  [ "$(cat "$MAINT_PLATFORM_LOG")" = "softwareupdate --list" ]
  [ ! -s "$MOCK_SUDO_LOG" ]
}

@test "sys maintenance: softwareupdate installs only no-restart labels by exact name" {
  export MOCK_SOFTWAREUPDATE_LIST=mixed
  export MOCK_SUDO_ALLOW="softwareupdate"

  run run_maintenance_zsh '
    _sys_step_exec _sys_update_platform_packages 1
    print -r -- "step:$?:${reply[1]}:${reply[2]}"
  ' brew unavailable darwin

  [ "$status" -eq 0 ]
  [[ "$output" == *"step:0:done:2 updates installed (Command Line Tools for Xcode-16.0, Safari18.1SonomaAuto-18.1); 1 update left for a restart (System Settings)"* ]]
  [[ "$output" == *"⚠ Updates that need a restart were not installed: macOS Sequoia 15.1-24B83."* ]]
  local expected_install
  expected_install='softwareupdate --install --no-scan Command\ Line\ Tools\ for\ Xcode-16.0 Safari18.1SonomaAuto-18.1'
  [ "$(cat "$MAINT_PLATFORM_LOG")" = \
    "softwareupdate --list"$'\n'"$expected_install" ]
  if (( EUID == 0 )); then
    [ ! -s "$MOCK_SUDO_LOG" ]
  else
    [ "$(cat "$MOCK_SUDO_LOG")" = "sudo $TEST_MOCK_BIN/$expected_install" ]
  fi
  ! grep -Eq -- 'macOS Sequoia|--all|--restart| -R|--user|--stdinpass' \
    "$MAINT_PLATFORM_LOG" "$MOCK_SUDO_LOG" || false
  [ ! -s "$MAINT_MUTATION_LOG" ]
}

@test "sys maintenance: a failed softwareupdate installation fails the step" {
  export MOCK_SOFTWAREUPDATE_LIST=mixed
  export MOCK_SOFTWAREUPDATE_INSTALL_STATUS=3
  export MOCK_SUDO_ALLOW="softwareupdate"

  run run_maintenance_zsh '
    _sys_step_exec _sys_update_platform_packages 1
    print -r -- "step:$?:${reply[1]}:${reply[2]}"
  ' brew unavailable darwin

  [ "$status" -eq 0 ]
  [[ "$output" == *"step:3:failed:softwareupdate --install failed (status 3)"* ]]
  [[ "$output" == *"softwareupdate could not install the listed updates."* ]]
  [[ "$output" == *"Updates that need a restart were not installed: macOS Sequoia 15.1-24B83."* ]]
  [ "$(wc -l < "$MAINT_PLATFORM_LOG")" -eq 2 ]
}

@test "sys maintenance: an unrecognized or unsafe softwareupdate list installs nothing" {
  local list_mode
  for list_mode in unrecognized unsafe-label; do
    : > "$MAINT_PLATFORM_LOG"
    : > "$MOCK_SUDO_LOG"
    export MOCK_SOFTWAREUPDATE_LIST="$list_mode"
    export MOCK_SUDO_ALLOW="softwareupdate"

    run run_maintenance_zsh '_sys_update_platform_packages 1' \
      brew unavailable darwin

    [ "$status" -eq 1 ]
    [[ "$output" == *"softwareupdate did not return a recognizable update list."* ]]
    [ "$(cat "$MAINT_PLATFORM_LOG")" = "softwareupdate --list" ]
    [ ! -s "$MOCK_SUDO_LOG" ]
  done
}

@test "sys maintenance: the softwareupdate parser reads current and older layouts" {
  cat <<'EOF' > "$TEST_TEMP_DIR/softwareupdate-older.txt"
Software Update Tool

Finding available software
Software Update found the following new or updated software:
   * Safari12.1.2MojaveAuto-12.1.2
	Safari (12.1.2), 67153K [recommended]
   * Security Update 2019-004-
	Security Update 2019-004 ( ), 1234K [recommended] [restart]
   * macOS 10.14.6 Update-
	macOS 10.14.6 Update ( ), 2604491K [recommended] [restart]
EOF

  run run_maintenance_zsh '
    _sys_macos_softwareupdate_parse "$(<"$TEST_TEMP_DIR/softwareupdate-older.txt")"
  '

  [ "$status" -eq 0 ]
  [ "$output" = $'Safari12.1.2MojaveAuto-12.1.2\tinstall\tSafari\nSecurity Update 2019-004-\trestart\tSecurity Update 2019-004\nmacOS 10.14.6 Update-\tos\tmacOS 10.14.6 Update' ]

  run run_maintenance_zsh '
    _sys_macos_softwareupdate_parse "$(printf "%s\n" "Software Update Tool" "" "Finding available software")"
  '
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "sys maintenance: the macOS plan lists softwareupdate, Homebrew, and tool steps" {
  printf '#!/usr/bin/env bash\nexit 97\n' > "$TEST_MOCK_BIN/brew"
  printf '#!/usr/bin/env bash\nexit 97\n' > "$TEST_MOCK_BIN/pipx"
  chmod +x "$TEST_MOCK_BIN/brew" "$TEST_MOCK_BIN/pipx"

  prepare_brew_review_fixture

  run run_maintenance_zsh '
    _sys_update_starship_applies() { return 1; }
    _sys_update_fzf_applies() { return 1; }
    _sys_update_gcloud_applies() { return 1; }
    _sys_update_uv_applies() { return 1; }
    _sys_update_node_applies() { return 1; }
    _sys_update_rust_applies() { return 1; }
    _sys_update_omz_applies() { return 1; }
    _sys_update_zsh_plugins_applies() { return 1; }
    update-system --dry-run --yes
  ' brew unavailable darwin

  [ "$status" -eq 0 ]
  [[ "$output" == *"1  Native packages  softwareupdate: no-restart updates · sudo"* ]]
  [[ "$output" == *"2  Homebrew         Homebrew formulae and casks · sudo for casks"* ]]
  [[ "$output" == *"3  pipx             pipx packages"* ]]
  [[ "$output" != *"APT"* ]]
  [[ "$output" != *"Snap"* ]]
  [ ! -s "$MAINT_PLATFORM_LOG" ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: native package aggregate dry-run invokes no backend" {
  local backend
  for backend in dnf pacman zypper apk softwareupdate; do
    : > "$MAINT_PLATFORM_LOG"
    : > "$MOCK_SUDO_LOG"

    run run_maintenance_zsh '
      _sys_step_applies() {
        [[ "$1" == "_sys_update_platform_packages" ]]
      }
      update-system --dry-run
    ' "$backend"

    [ "$status" -eq 0 ]
    [[ "$output" == *"Native packages"* ]]
    [ ! -s "$MAINT_PLATFORM_LOG" ]
    [ ! -s "$MOCK_SUDO_LOG" ]
  done

  [ ! -s "$MAINT_NETWORK_LOG" ]
  [ ! -s "$MAINT_SHELL_LOG" ]
  [ ! -s "$MAINT_SIGNAL_LOG" ]
}

@test "sys maintenance: aggregate dispatches every native package backend safely" {
  local backend expected_calls privileged_program
  for backend in dnf pacman zypper apk softwareupdate; do
    : > "$MAINT_PLATFORM_LOG"
    : > "$MOCK_SUDO_LOG"
    export MOCK_SUDO_ALLOW="$backend"
    if [[ "$backend" == "apk" ]]; then
      export APK_WAIT=600
    else
      unset APK_WAIT
    fi
    privileged_program="$TEST_MOCK_BIN/$backend"

    run run_maintenance_zsh '
      dnf pacman zypper apk softwareupdate() {
        print -r -- "unexpected-function:$0" >> "$MAINT_SHELL_LOG"
        return 97
      }
      _sys_dnf_resolve_trusted_program() {
        [[ "$1" == "dnf" ]] || return 97
        REPLY="$TEST_MOCK_BIN/dnf"
      }
      _sys_dnf_major_version() {
        [[ "$1" == "$TEST_MOCK_BIN/dnf" ]] || return 97
        REPLY=4
      }
      _sys_step_applies() {
        [[ "$1" == "_sys_update_platform_packages" ]]
      }
      update-system --yes
    ' "$backend"

    [ "$status" -eq 0 ]
    [[ "$output" == *"Backend:"*"$backend"* ]]
    if [[ "$backend" == softwareupdate ]]; then
      [[ "$output" == *"✔ [1/1] Native packages — done: 1 update installed (ZDX Example-1.1)"* ]]
    else
      [[ "$output" == *"✔ [1/1] Native packages — done: $backend upgrade completed"* ]]
    fi
    case "$backend" in
      dnf)
        grep -Fxq -- \
          'dnf --setopt=exit_on_lock=True --setopt=retries=1 -q check-update' \
          "$MAINT_PLATFORM_LOG"
        grep -Fxq -- \
          'dnf --setopt=exit_on_lock=True --setopt=retries=1 -y upgrade --refresh' \
          "$MAINT_PLATFORM_LOG"
        [ "$(grep -c -- '--setopt=exit_on_lock=True' \
          "$MAINT_PLATFORM_LOG")" -eq 2 ]
        [ "$(grep -c -- '--setopt=retries=1' \
          "$MAINT_PLATFORM_LOG")" -eq 2 ]
        expected_calls=2
        ;;
      pacman)
        grep -Fxq -- 'pacman -Qu' "$MAINT_PLATFORM_LOG"
        grep -Fxq -- 'pacman -Syu --noconfirm' "$MAINT_PLATFORM_LOG"
        expected_calls=2
        ;;
      zypper)
        grep -Fxq -- \
          'zypper --non-interactive list-updates' "$MAINT_PLATFORM_LOG"
        grep -Fxq -- \
          'zypper --non-interactive refresh' "$MAINT_PLATFORM_LOG"
        grep -Fxq -- \
          'zypper --non-interactive update -y' "$MAINT_PLATFORM_LOG"
        expected_calls=3
        ;;
      apk)
        grep -Fxq -- 'apk version -l \<' "$MAINT_PLATFORM_LOG"
        grep -Fxq -- 'apk --wait 0 update' "$MAINT_PLATFORM_LOG"
        grep -Fxq -- 'apk --wait 0 upgrade' "$MAINT_PLATFORM_LOG"
        expected_calls=3
        ;;
      softwareupdate)
        grep -Fxq -- 'softwareupdate --list' "$MAINT_PLATFORM_LOG"
        grep -Fxq -- \
          'softwareupdate --install --no-scan ZDX\ Example-1.1' \
          "$MAINT_PLATFORM_LOG"
        expected_calls=2
        ;;
    esac
    [ "$(wc -l < "$MAINT_PLATFORM_LOG")" -eq "$expected_calls" ]
    [ "$(command -v "$backend")" = "$TEST_MOCK_BIN/$backend" ]
    [ "$(command -v sudo)" = "$TEST_MOCK_BIN/sudo" ]
    if (( EUID == 0 )); then
      [ ! -s "$MOCK_SUDO_LOG" ]
    else
      [ "$(wc -l < "$MOCK_SUDO_LOG")" -eq "$expected_calls" ]
      grep -Fxq -- "sudo -n true" "$MOCK_SUDO_LOG"
      while IFS= read -r sudo_call; do
        [[ "$sudo_call" == "sudo -n true" \
          || "$sudo_call" == "sudo -n $privileged_program"* ]] || return 1
      done < "$MOCK_SUDO_LOG"
      [[ "$output" == *"Privileged operation: sudo -n $privileged_program"* ]]
    fi
  done

  [ ! -s "$MAINT_MUTATION_LOG" ]
  [ ! -s "$MAINT_NETWORK_LOG" ]
  [ ! -s "$MAINT_SHELL_LOG" ]
  [ ! -s "$MAINT_SIGNAL_LOG" ]
}

@test "sys maintenance: aggregate forwards only explicit consent to native step" {
  run run_maintenance_zsh '
    _sys_step_applies() {
      [[ "$1" == "_sys_update_platform_packages" ]]
    }
    _sys_update_platform_packages() {
      print -r -- "$1" >> "$MAINT_MUTATION_LOG"
    }
    _sys_update_preauthenticate() { REPLY=0; }
    update-system --yes --safe-only
  '

  [ "$status" -eq 0 ]
  [ "$(cat "$MAINT_MUTATION_LOG")" = "1" ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: aggregate update includes every applicable step by default" {
  run run_maintenance_zsh '
    _sys_step_applies() {
      case "$1" in
        update-uv-system|update-fzf|update-omz|update-zsh-plugins)
          return 0 ;;
        *) return 1 ;;
      esac
    }
    update-uv-system() {
      print -r -- "safe:update-uv-system" >> "$MAINT_MUTATION_LOG"
    }
    update-fzf() {
      print -r -- "remote:update-fzf" >> "$MAINT_MUTATION_LOG"
    }
    update-omz() {
      print -r -- "remote:update-omz" >> "$MAINT_MUTATION_LOG"
    }
    update-zsh-plugins() {
      print -r -- "remote:update-zsh-plugins" >> "$MAINT_MUTATION_LOG"
    }
    update-system --yes
  '

  [ "$status" -eq 0 ]
  [ "$(cat "$MAINT_MUTATION_LOG")" = \
    $'remote:update-fzf\nsafe:update-uv-system\nremote:update-omz\nremote:update-zsh-plugins' ]
  [[ "$output" == *"Oh My Zsh"* ]]
  [[ "$output" == *"Zsh Plugins"* ]]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: aggregate executes exactly the entries it authorized" {
  run run_maintenance_zsh '
    typeset -i applicability_calls=0
    _sys_step_applies() {
      (( ++applicability_calls ))
      if (( applicability_calls <= 14 )); then
        [[ "$1" == "update-uv-system" ]]
      else
        [[ "$1" == "update-pipx" ]]
      fi
    }
    update-uv-system() {
      print -r -- "authorized:update-uv-system" >> "$MAINT_MUTATION_LOG"
    }
    update-pipx() {
      print -r -- "unauthorized:update-pipx" >> "$MAINT_MUTATION_LOG"
      return 97
    }

    update-system --yes || return
    print -r -- "applicability-calls:$applicability_calls"
  '

  [ "$status" -eq 0 ]
  # Planning evaluates each of the 14 plan entries once; execution never replans.
  [[ "$output" == *"applicability-calls:14"* ]]
  [ "$(cat "$MAINT_MUTATION_LOG")" = "authorized:update-uv-system" ]
  [[ "$output" == *"uv"* ]]
  [[ "$output" != *"pipx"* ]]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: aggregate update steps receive closed stdin" {
  run run_maintenance_zsh '
    _sys_step_applies() { [[ "$1" == "update-uv-system" ]]; }
    update-uv-system() {
      local unexpected_input=""
      if IFS= read -r unexpected_input; then
        print -r -- "unexpected-input:$unexpected_input" \
          >> "$MAINT_MUTATION_LOG"
        return 97
      fi
      print -r -- "stdin:closed" >> "$MAINT_MUTATION_LOG"
    }

    update-system --yes --safe-only <<< "untrusted-input"
  '

  [ "$status" -eq 0 ]
  [ "$(cat "$MAINT_MUTATION_LOG")" = "stdin:closed" ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: one interactive aggregate authorization covers every step" {
  has_util_linux_script || skip "util-linux script is unavailable"

  # script runs its command through $SHELL -c; a Zsh there would start
  # without -f.
  export SHELL=/bin/sh
  run script -qefc \
    "zsh -fc 'emulate -R zsh; source \"$TEST_SUITE_ROOT/functions/sys-menu.zsh\" || exit 98
_sys_capabilities_refresh_for_command() { return 0 }
_sys_step_applies() { [[ \"\$1\" == \"update-fzf\" ]] }
update-fzf() { print -r -- \"fzf:\${(j: :)@}\" >> \"\$MAINT_MUTATION_LOG\" }
_sys_confirm() { return 0 }
NO_COLOR=1 update-system'" \
    /dev/null

  [ "$status" -eq 0 ]
  [ "$(cat "$MAINT_MUTATION_LOG")" = "fzf:--yes" ]
  [[ "$output" == *"Aggregate plan authorized"* ]]
  [[ "$output" == *"System update completed successfully"* ]]
}

@test "sys maintenance: Git-owned updates cannot prompt and bound stalled transfers" {
  local omz_repo="$HOME/.oh-my-zsh"
  create_maintenance_git_repo \
    "$omz_repo" 'https://example.invalid/ohmyzsh.git'
  export MAINT_OMZ_REPO="$omz_repo"

  run run_maintenance_zsh '
    export ZSH="$MAINT_OMZ_REPO"
    export GIT_SSH_COMMAND=""
    _sys_run_logged() {
      {
        print -r -- "prompt:${GIT_TERMINAL_PROMPT:-unset}"
        print -r -- "ssh:${GIT_SSH_COMMAND:-unset}"
        print -r -- "askpass:${GIT_ASKPASS-unset}:${SSH_ASKPASS-unset}"
        print -r -- "cfg:${GIT_CONFIG_COUNT:-0}:${GIT_CONFIG_KEY_0:-}=${GIT_CONFIG_VALUE_0:-}:${GIT_CONFIG_KEY_1:-}=${GIT_CONFIG_VALUE_1:-}"
      } >> "$MAINT_MUTATION_LOG"
      return 0
    }
    update-omz --yes
  '

  [ "$status" -eq 0 ]
  grep -Fxq -- "prompt:0" "$MAINT_MUTATION_LOG"
  grep -Fq -- "ssh:ssh -o BatchMode=yes -o ConnectTimeout=15" \
    "$MAINT_MUTATION_LOG"
  # An empty GIT_ASKPASS also disables core.askPass; unset would not.
  grep -Fxq -- "askpass::unset" "$MAINT_MUTATION_LOG"
  grep -Fxq -- \
    "cfg:2:http.lowSpeedLimit=1024:http.lowSpeedTime=60" \
    "$MAINT_MUTATION_LOG"
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: a caller-provided Git SSH command is preserved" {
  local omz_repo="$HOME/.oh-my-zsh"
  create_maintenance_git_repo \
    "$omz_repo" 'https://example.invalid/ohmyzsh.git'
  export MAINT_OMZ_REPO="$omz_repo"

  run run_maintenance_zsh '
    export ZSH="$MAINT_OMZ_REPO"
    export GIT_SSH_COMMAND="ssh -F $HOME/custom-ssh-config"
    _sys_run_logged() {
      print -r -- "ssh:${GIT_SSH_COMMAND:-unset}" >> "$MAINT_MUTATION_LOG"
      return 0
    }
    update-omz --yes
  '

  [ "$status" -eq 0 ]
  grep -Fxq -- "ssh:ssh -F $HOME/custom-ssh-config" "$MAINT_MUTATION_LOG"
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: privileged plans pre-authenticate sudo once when promptable" {
  cat <<'EOF' > "$TEST_MOCK_BIN/sudo"
#!/usr/bin/env bash
{
  printf 'sudo'
  printf ' %q' "$@"
  printf '\n'
} >> "$MOCK_SUDO_LOG"
[[ "$1" == "-n" ]] && exit 1
[[ "$1" == "-v" ]] && exit 0
exit 97
EOF
  chmod +x "$TEST_MOCK_BIN/sudo"

  run run_maintenance_zsh '
    _sys_update_can_prompt() { return 0 }
    _sys_update_preauthenticate \
      "APT;update-apt" "uv;update-uv-system"
  ' apt

  [ "$status" -eq 0 ]
  grep -Fxq -- "sudo -n true" "$MOCK_SUDO_LOG"
  [ "$(grep -Fxc -- "sudo -v" "$MOCK_SUDO_LOG")" -eq 1 ]
  [[ "$output" == *"authenticate once"* ]]
  [ ! -s "$MAINT_MUTATION_LOG" ]
  [ ! -s "$MAINT_SIGNAL_LOG" ]
}

@test "sys maintenance: one interactive sudo authorization covers aggregate APT" {
  (( EUID != 0 )) || skip "sudo prefix is not used for direct-root execution"
  export MOCK_APT_MUTATIONS_SUCCEED=1
  export MOCK_SUDO_ALLOW="__validate__,apt-get,env"

  run run_maintenance_zsh '
    _sys_step_applies() { [[ "$1" == "update-apt" ]]; }
    _sys_package_manager_busy() { return 1; }
    _sys_apt_dpkg_state_clean() { return 0; }
    _sys_update_can_prompt() { return 0; }
    update-system --yes --safe-only
  ' apt

  [ "$status" -eq 0 ]
  [ -s "$MOCK_SUDO_LOG" ]
  [ "$(grep -Fxc -- 'sudo -n true' "$MOCK_SUDO_LOG")" -eq 1 ]
  [ "$(grep -Fxc -- 'sudo -v' "$MOCK_SUDO_LOG")" -eq 1 ]
  grep -Fxq -- 'sudo -n -v' "$MOCK_SUDO_LOG"
  if grep -vFx -- 'sudo -v' "$MOCK_SUDO_LOG" \
    | grep -Evq -- '^sudo -n '; then
    return 1
  fi
  grep -Fxq -- "$(expected_sudo_apt_call update)" "$MOCK_SUDO_LOG"
  grep -Fxq -- \
    "$(expected_sudo_apt_call full-upgrade -y)" "$MOCK_SUDO_LOG"
  grep -Fxq -- \
    "$(expected_sudo_apt_call autoremove -y)" "$MOCK_SUDO_LOG"
}

@test "sys maintenance: sudo refresher stops after the last privileged step" {
  run run_maintenance_zsh '
    _sys_step_applies() {
      [[ "$1" == "update-apt" || "$1" == "update-snap" \
        || "$1" == "update-uv-system" ]]
    }
    _sys_apt_plan_blocker() { REPLY=""; }
    _sys_update_preauthenticate() {
      print -r -- "preauthenticate" >> "$MAINT_MUTATION_LOG"
      REPLY=1
    }
    _sys_update_start_sudo_keepalive() {
      [[ "$1" == 1 ]] || return 97
      print -r -- "keepalive:start" >> "$MAINT_MUTATION_LOG"
      REPLY=4242
    }
    _sys_update_stop_sudo_keepalive() {
      [[ "$1" == 4242 ]] || return 97
      print -r -- "keepalive:stop" >> "$MAINT_MUTATION_LOG"
    }
    update-apt() {
      print -r -- "update-apt" >> "$MAINT_MUTATION_LOG"
    }
    update-snap() {
      print -r -- "update-snap" >> "$MAINT_MUTATION_LOG"
    }
    update-uv-system() {
      print -r -- "update-uv-system" >> "$MAINT_MUTATION_LOG"
    }

    update-system --yes --safe-only
  ' apt

  [ "$status" -eq 0 ]
  [ "$(cat "$MAINT_MUTATION_LOG")" = \
    $'preauthenticate\nkeepalive:start\nupdate-apt\nupdate-snap\nkeepalive:stop\nupdate-uv-system' ]
  [ "$(grep -c '^keepalive:start$' "$MAINT_MUTATION_LOG")" -eq 1 ]
  [ "$(grep -c '^keepalive:stop$' "$MAINT_MUTATION_LOG")" -eq 1 ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: Darwin Homebrew keeps sudo refresh active through its step" {
  (( EUID != 0 )) || skip "sudo preauthentication is not used as root"
  export MOCK_SUDO_ALLOW="true"

  run run_maintenance_zsh '
    _sys_update_step_requires_privilege update-brew || return 97
    _sys_step_applies() {
      [[ "$1" == "update-brew" || "$1" == "update-uv-system" ]]
    }
    _sys_update_start_sudo_keepalive() {
      [[ "$1" == 1 ]] || return 97
      print -r -- "keepalive:start" >> "$MAINT_MUTATION_LOG"
      REPLY=4242
    }
    _sys_update_stop_sudo_keepalive() {
      [[ "$1" == 4242 ]] || return 97
      print -r -- "keepalive:stop" >> "$MAINT_MUTATION_LOG"
    }
    update-brew() {
      print -r -- "update-brew" >> "$MAINT_MUTATION_LOG"
    }
    update-uv-system() {
      print -r -- "update-uv-system" >> "$MAINT_MUTATION_LOG"
    }

    update-system --yes --safe-only
  ' brew unavailable darwin

  [ "$status" -eq 0 ]
  [ "$(cat "$MAINT_MUTATION_LOG")" = \
    $'keepalive:start\nupdate-brew\nkeepalive:stop\nupdate-uv-system' ]
  [ "$(cat "$MOCK_SUDO_LOG")" = "sudo -n true" ]
  [ ! -s "$MAINT_SIGNAL_LOG" ]
  [ ! -s "$MAINT_NETWORK_LOG" ]
  [ ! -s "$MAINT_SHELL_LOG" ]
}

@test "sys maintenance: Linuxbrew does not require sudo or a refresher" {
  run run_maintenance_zsh '
    if _sys_update_step_requires_privilege update-brew; then
      print -r -- "unexpected:privileged" >> "$MAINT_MUTATION_LOG"
      return 97
    fi
    _sys_step_applies() { [[ "$1" == "update-brew" ]]; }
    _sys_update_start_sudo_keepalive() {
      print -r -- "unexpected:keepalive" >> "$MAINT_MUTATION_LOG"
      return 97
    }
    update-brew() {
      print -r -- "update-brew" >> "$MAINT_MUTATION_LOG"
    }

    update-system --yes --safe-only
  ' brew

  [ "$status" -eq 0 ]
  [ "$(cat "$MAINT_MUTATION_LOG")" = "update-brew" ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: Homebrew preauthentication guidance is platform-specific" {
  (( EUID != 0 )) || skip "sudo preauthentication is not used as root"
  export MOCK_SUDO_ALLOW="__validate__"

  run run_maintenance_zsh '
    _sys_update_can_prompt() { return 0; }
    _sys_update_preauthenticate \
      "APT;update-apt" "Homebrew;update-brew"
  ' apt unavailable linux

  [ "$status" -eq 0 ]
  [[ "$output" == *"Later ZDX privilege calls use sudo -n."* ]]
  [[ "$output" != *"macOS Homebrew cask operations"* ]]

  : > "$MOCK_SUDO_LOG"
  run run_maintenance_zsh '
    _sys_update_can_prompt() { return 0; }
    _sys_update_preauthenticate \
      "Native packages;_sys_update_platform_packages" \
      "Homebrew;update-brew"
  ' brew unavailable darwin

  [ "$status" -eq 0 ]
  [[ "$output" == *"Later ZDX privilege calls use sudo -n."* ]]
  [[ "$output" == \
    *"macOS Homebrew cask operations use a fixed non-interactive askpass guard."* ]]
  [ "$(grep -Fxc -- 'sudo -v' "$MOCK_SUDO_LOG")" -eq 1 ]
}

@test "sys maintenance: fail-fast always cleans up the sudo refresher" {
  run run_maintenance_zsh '
    _sys_step_applies() {
      [[ "$1" == "update-apt" || "$1" == "update-snap" ]]
    }
    _sys_apt_plan_blocker() { REPLY=""; }
    _sys_update_preauthenticate() {
      print -r -- "preauthenticate" >> "$MAINT_MUTATION_LOG"
      REPLY=1
    }
    _sys_update_start_sudo_keepalive() {
      [[ "$1" == 1 ]] || return 97
      print -r -- "keepalive:start" >> "$MAINT_MUTATION_LOG"
      REPLY=4242
    }
    _sys_update_stop_sudo_keepalive() {
      [[ "$1" == 4242 ]] || return 97
      print -r -- "keepalive:stop" >> "$MAINT_MUTATION_LOG"
    }
    update-apt() {
      print -r -- "update-apt" >> "$MAINT_MUTATION_LOG"
      return 41
    }
    update-snap() {
      print -r -- "unexpected:update-snap" >> "$MAINT_MUTATION_LOG"
      return 97
    }

    update-system --fail-fast --yes --safe-only
  ' apt

  [ "$status" -eq 1 ]
  [ "$(cat "$MAINT_MUTATION_LOG")" = \
    $'preauthenticate\nkeepalive:start\nupdate-apt\nkeepalive:stop' ]
  [ "$(grep -c '^keepalive:start$' "$MAINT_MUTATION_LOG")" -eq 1 ]
  [ "$(grep -c '^keepalive:stop$' "$MAINT_MUTATION_LOG")" -eq 1 ]
  [[ "$output" == *"Aborting after first failure (--fail-fast): APT"* ]]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: a failed sudo refresh is not retried and the worker is stopped" {
  (( EUID != 0 )) || skip "sudo refresher is not used as root"
  export KEEPALIVE_READY_FIFO="$TEST_TEMP_DIR/keepalive-ready.fifo"
  export KEEPALIVE_RELEASE_FIFO="$TEST_TEMP_DIR/keepalive-release.fifo"
  mkfifo "$KEEPALIVE_READY_FIFO" "$KEEPALIVE_RELEASE_FIFO"

  cat <<'EOF' > "$TEST_MOCK_BIN/sudo"
#!/usr/bin/env bash
{
  printf 'sudo'
  printf ' %q' "$@"
  printf '\n'
} >> "$MOCK_SUDO_LOG"

if [[ "$*" == "-n -v" ]]; then
  refresh_count=$(grep -Fxc -- 'sudo -n -v' "$MOCK_SUDO_LOG")
  [[ "$refresh_count" -eq 1 ]]
  exit
fi
exit 97
EOF
  chmod +x "$TEST_MOCK_BIN/sudo"

  run run_maintenance_zsh '
    zmodload zsh/zselect || return 99
    functions[_test_sliced_keepalive_wait]="$functions[_sys_update_sudo_keepalive_wait]"
    typeset -gi test_keepalive_waits=0
    _sys_update_sudo_keepalive_wait() {
      (( ++test_keepalive_waits ))
      if (( test_keepalive_waits > 3 )); then
        _test_sliced_keepalive_wait
        return $?
      fi
      print -r -- ready > "$KEEPALIVE_READY_FIFO"
      local release=""
      IFS= read -r release < "$KEEPALIVE_RELEASE_FIFO"
      print -r -- "pause:$release" >> "$MAINT_MUTATION_LOG"
      return 1
    }
    _test_failed_refresh_lifecycle() {
      local keepalive_handle="" worker_pid="" ready="" step
      _sys_update_start_sudo_keepalive 1 || return $?
      keepalive_handle="$REPLY"
      [[ "$keepalive_handle" \
        =~ "^zdx-sudo-keepalive-[0-9]+-[0-9]+-[0-9]+-[0-9]+\$" ]] || return 97
      worker_pid="${${keepalive_handle#zdx-sudo-keepalive-}%%-*}"

      {
        for step in one two; do
          IFS= read -r ready < "$KEEPALIVE_READY_FIFO" || return 97
          [[ "$ready" == ready ]] || return 97
          print -r -- "$step" > "$KEEPALIVE_RELEASE_FIFO" || return 97
        done
        IFS= read -r ready < "$KEEPALIVE_READY_FIFO" || return 97
        [[ "$ready" == ready ]] || return 97
        builtin kill -0 "$worker_pid" 2>/dev/null || return 96
        print -r -- "worker:alive" >> "$MAINT_MUTATION_LOG"
        print -r -- three > "$KEEPALIVE_RELEASE_FIFO" || return 97
      } always {
        _sys_update_stop_sudo_keepalive "$keepalive_handle" \
          || print -r -- "stop:unconfirmed" >> "$MAINT_MUTATION_LOG"
      }

      local -i attempt=0
      while builtin kill -0 "$worker_pid" 2>/dev/null \
        && (( ++attempt <= 300 )); do
        zselect -t 1
      done
      builtin kill -0 "$worker_pid" 2>/dev/null && return 95
      print -r -- "worker:stopped" >> "$MAINT_MUTATION_LOG"
    }

    _test_failed_refresh_lifecycle
  '

  [ "$status" -eq 0 ]
  [ "$(grep -Fxc -- 'sudo -n -v' "$MOCK_SUDO_LOG")" -eq 2 ]
  [ "$(grep -c '^pause:' "$MAINT_MUTATION_LOG")" -eq 3 ]
  grep -Fxq -- "worker:alive" "$MAINT_MUTATION_LOG"
  grep -Fxq -- "worker:stopped" "$MAINT_MUTATION_LOG"
  ! grep -Fxq -- "stop:unconfirmed" "$MAINT_MUTATION_LOG" || false
  [[ "$output" == *"Sudo timestamp refresh failed during this run"* ]]
  [ ! -s "$MAINT_SIGNAL_LOG" ]
  [ ! -s "$MAINT_NETWORK_LOG" ]
  [ ! -s "$MAINT_SHELL_LOG" ]
}

@test "sys maintenance: only a refresher that acknowledges its stop ends cleanly" {
  (( EUID != 0 )) || skip "sudo refresher is not used as root"
  run run_maintenance_zsh '
    zmodload zsh/system || return 99
    local last_record=""
    local -i stop_rc=0
    # Every worker reports ready and then ends the status pipe.
    _sys_update_sudo_keepalive_worker() {
      print -r -- "zdx-sudo-keepalive-ready ${sysparams[pid]} ok"
      [[ -z "$last_record" ]] \
        || print -r -- "${last_record/PID/${sysparams[pid]}}"
    }
    for last_record in "" \
      "zdx-sudo-keepalive-ready PID ok" "zdx-sudo-keepalive-stopped 1 ok" \
      "zdx-sudo-keepalive-stopped PID ok"; do
      _sys_update_start_sudo_keepalive 1 || return 98
      stop_rc=0
      _sys_update_stop_sudo_keepalive "$REPLY" || stop_rc=$?
      print -r -- "stop:$stop_rc:$last_record"
    done
  '

  [ "$status" -eq 0 ]
  [ "$output" = $'stop:1:\nstop:1:zdx-sudo-keepalive-ready PID ok\nstop:1:zdx-sudo-keepalive-stopped 1 ok\nstop:0:zdx-sudo-keepalive-stopped PID ok' ]
}

@test "sys maintenance: an aggregate with a sudo refresher keeps the reply array of its caller" {
  (( EUID != 0 )) || skip "sudo refresher is not used as root"
  export MOCK_SUDO_ALLOW="__validate__"
  run run_maintenance_zsh '
    _sys_step_applies() { [[ "$1" == update-snap ]]; }
    _sys_update_preauthenticate() { REPLY=1; }
    update-snap() { return 0; }
    reply=(caller values)
    update-system --yes || return $?
    print -r -- "reply:${(j:,:)reply}"
  ' apt

  [ "$status" -eq 0 ]
  [ "$(cat "$MOCK_SUDO_LOG")" = "sudo -n -v" ]
  [[ "$output" == *"reply:caller,values"* ]]
}

@test "sys maintenance: a refresher that cannot renew the timestamp warns at start" {
  (( EUID != 0 )) || skip "sudo refresher is not used as root"
  export KEEPALIVE_WORKER_PID_FILE="$TEST_TEMP_DIR/keepalive-worker.pid"

  cat <<'EOF' > "$TEST_MOCK_BIN/sudo"
#!/usr/bin/env bash
{
  printf 'sudo'
  printf ' %q' "$@"
  printf '\n'
} >> "$MOCK_SUDO_LOG"
# The worker runs this refresh itself, so the parent is the worker.
printf '%s\n' "$PPID" > "$KEEPALIVE_WORKER_PID_FILE"
exit 1
EOF
  chmod +x "$TEST_MOCK_BIN/sudo"

  run run_maintenance_zsh '
    zmodload zsh/zselect || return 99
    local -i start_rc=0
    _sys_update_start_sudo_keepalive 1 || start_rc=$?
    print -r -- "start:$start_rc:[$REPLY]"
    local worker_pid="$(<"$KEEPALIVE_WORKER_PID_FILE")"
    [[ "$worker_pid" == <-> && "$worker_pid" != "${sysparams[pid]}" ]] \
      || return 97
    local -i attempt=0
    while builtin kill -0 "$worker_pid" 2>/dev/null \
      && (( ++attempt <= 300 )); do
      zselect -t 1
    done
    builtin kill -0 "$worker_pid" 2>/dev/null \
      && print -r -- "worker:running" || print -r -- "worker:gone"
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"start:1:[]"* ]]
  [[ "$output" == *"Sudo timestamp refresh does not work in this terminal session (sudo -n -v failed)"* ]]
  [[ "$output" == *"worker:gone"* ]]
  [ "$(cat "$MOCK_SUDO_LOG")" = "sudo -n -v" ]
  [ ! -s "$MAINT_SIGNAL_LOG" ]
}

@test "sys maintenance: the sudo refresher never renews for an exited caller" {
  (( EUID != 0 )) || skip "sudo refresher is not used as root"
  export KEEPALIVE_RELEASE_FIFO="$TEST_TEMP_DIR/keepalive-release.fifo"
  export KEEPALIVE_HANDLE_FILE="$TEST_TEMP_DIR/keepalive-handle"
  mkfifo "$KEEPALIVE_RELEASE_FIFO"
  export MOCK_SUDO_ALLOW="__validate__"

  run run_maintenance_zsh '
    zmodload zsh/zselect zsh/system || return 99
    _sys_update_sudo_keepalive_wait() {
      local release=""
      IFS= read -r release < "$KEEPALIVE_RELEASE_FIFO"
      return 1
    }
    # The caller is a subshell that starts the refresher and then dies
    # without any cleanup.
    (
      _sys_update_start_sudo_keepalive 1 || exit 97
      print -r -- "$REPLY" > "$KEEPALIVE_HANDLE_FILE"
      builtin kill -KILL "${sysparams[pid]}"
    )
    local keepalive_handle="$(<"$KEEPALIVE_HANDLE_FILE")"
    local worker_pid="${${keepalive_handle#zdx-sudo-keepalive-}%%-*}"
    [[ "$worker_pid" == <-> ]] || return 97
    print -r -- next > "$KEEPALIVE_RELEASE_FIFO"
    local -i attempt=0
    while builtin kill -0 "$worker_pid" 2>/dev/null \
      && (( ++attempt <= 300 )); do
      zselect -t 1
    done
    builtin kill -0 "$worker_pid" 2>/dev/null \
      && print -r -- "worker:running" || print -r -- "worker:gone"
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"worker:gone"* ]]
  [ "$(cat "$MOCK_SUDO_LOG")" = "sudo -n -v" ]
  [ ! -s "$MAINT_SIGNAL_LOG" ]
}

@test "sys maintenance: interactive sudo keepalive shares the session without job UI" {
  (( EUID != 0 )) || skip "sudo refresher is not used as root"
  has_util_linux_script || skip "util-linux script is unavailable"

  cat <<'EOF' > "$TEST_MOCK_BIN/sudo"
#!/usr/bin/env bash
{
  printf 'sudo'
  printf ' %q' "$@"
  printf '\n'
} >> "$MOCK_SUDO_LOG"
[[ "$*" == "-n -v" ]]
EOF
  chmod +x "$TEST_MOCK_BIN/sudo"

  export ZDX_KEEPALIVE_PTY_CODE='
    emulate -R zsh
    # emulate -R keeps job control, without which no job UI could show.
    [[ -o monitor ]] || exit 97
    source "$TEST_SUITE_ROOT/functions/sys-menu.zsh" || exit 98
    _SYS_CAPABILITIES=(
      architecture x86_64
      environment native
      os linux
      package_manager apt
      privilege sudo
    )
    _SYS_CAPABILITIES_READY=1
    _sys_has_capability() {
      [[ "$1" == "privilege:sudo" ]]
    }
    command() {
      if [[ "${1:-}" == "-v" && "${2:-}" == "sudo" ]]; then
        print -r -- "$TEST_MOCK_BIN/sudo"
        return 0
      fi
      if [[ "${1:-}" == "sudo" ]]; then
        shift
        "$TEST_MOCK_BIN/sudo" "$@"
        return $?
      fi
      builtin command "$@"
    }

    _sys_update_start_sudo_keepalive 1 || return $?
    keepalive_handle="$REPLY"
    worker_pid="${${keepalive_handle#zdx-sudo-keepalive-}%%-*}"
    builtin kill -0 "$worker_pid" 2>/dev/null || return 96

    # sudo keys its default timestamps by controlling terminal and session.
    # This file mocks ps, so the host procps program reports them.
    ps_program=/bin/ps
    [[ -x "$ps_program" ]] || ps_program=/usr/bin/ps
    shell_session=(${=$("$ps_program" -o sid=,tty= -p $$)})
    worker_session=(${=$("$ps_program" -o sid=,tty= -p $worker_pid)})
    print -r -- "PTY_SHELL_SESSION:${(j: :)shell_session}"
    print -r -- "PTY_WORKER_SESSION:${(j: :)worker_session}"

    print -r -- PTY_JOBS_BEFORE_BEGIN
    jobs -p
    print -r -- PTY_JOBS_BEFORE_END

    _sys_update_stop_sudo_keepalive "$keepalive_handle" || return 95

    print -r -- PTY_JOBS_AFTER_BEGIN
    jobs -p
    print -r -- PTY_JOBS_AFTER_END
    print -r -- PTY_AFTER
  '

  # The keepalive must not show job UI, which needs an interactive shell (-i)
  # on the pseudo-terminal; -f skips every startup file but the system zshenv.
  # script runs its command through $SHELL -c, so that shell is /bin/sh.
  export SHELL=/bin/sh
  run script -qefc 'NO_COLOR=1 zsh -fic "$ZDX_KEEPALIVE_PTY_CODE"' \
    /dev/null

  [ "$status" -eq 0 ]
  local pty_output="${output//$'\r'/}"
  local shell_session worker_session
  shell_session=$(sed -n 's/^PTY_SHELL_SESSION://p' <<< "$pty_output")
  worker_session=$(sed -n 's/^PTY_WORKER_SESSION://p' <<< "$pty_output")
  [[ "$shell_session" =~ ^[0-9]+\ [^?[:space:]]+$ ]]
  [ "$worker_session" = "$shell_session" ]
  [[ "$pty_output" == \
    *$'PTY_JOBS_BEFORE_BEGIN\nPTY_JOBS_BEFORE_END'* ]]
  [[ "$pty_output" == \
    *$'PTY_JOBS_AFTER_BEGIN\nPTY_JOBS_AFTER_END'* ]]
  [[ "$pty_output" == *"PTY_AFTER"* ]]
  if grep -Eq '^\[[0-9]+\].*(terminated|done|running)' \
    <<< "$pty_output"; then
    return 1
  fi
  [ "$(cat "$MOCK_SUDO_LOG")" = "sudo -n -v" ]
  [ ! -s "$MAINT_SIGNAL_LOG" ]
  [ ! -s "$MAINT_NETWORK_LOG" ]
  [ ! -s "$MAINT_SHELL_LOG" ]
}

@test "sys maintenance: unprivileged plans skip sudo and unpromptable plans only probe" {
  run run_maintenance_zsh '
    _sys_update_can_prompt() { return 0 }
    _sys_update_preauthenticate "uv;update-uv-system"
  ' apt

  [ "$status" -eq 0 ]
  assert_no_privilege_network_or_signal

  run run_maintenance_zsh '
    _sys_update_preauthenticate "APT;update-apt"
  ' apt

  [ "$status" -eq 0 ]
  if (( EUID == 0 )); then
    [ ! -s "$MOCK_SUDO_LOG" ]
  else
    [ "$(cat "$MOCK_SUDO_LOG")" = "sudo -n true" ]
  fi
  [[ "$output" != *"sudo -v"* ]]
  [ ! -s "$MAINT_NETWORK_LOG" ]
  [ ! -s "$MAINT_SHELL_LOG" ]
  [ ! -s "$MAINT_SIGNAL_LOG" ]
}

@test "sys maintenance: a stalled Homebrew metadata refresh fails the step visibly" {
  cat <<'EOF' > "$TEST_MOCK_BIN/brew"
#!/usr/bin/env bash
exit 96
EOF
  chmod +x "$TEST_MOCK_BIN/brew"

  prepare_brew_review_fixture

  run run_maintenance_zsh '
    _sys_brew_askpass_program() { REPLY="/usr/bin/false"; }
    functions[_sys_test_phase_timeout]=$functions[_sys_run_with_timeout]
    _sys_run_with_timeout() {
      if [[ "$1" != 120 ]]; then
        _sys_test_phase_timeout "$@"
        return $?
      fi
      [[ "$1" == 120 \
        && "$2" == "$TEST_MOCK_BIN/brew" \
        && "$3" == "update" \
        && $# -eq 3 \
        && "$HOMEBREW_CURL_RETRIES" == 0 \
        && "$HOMEBREW_NO_ANALYTICS" == 1 \
        && "$SUDO_ASKPASS" == "/usr/bin/false" ]] || return 97
      print -r -- "bounded:$1:${(j: :)@[2,-1]}" >> "$MAINT_MUTATION_LOG"
      return 124
    }
    update-brew --yes
  ' brew unavailable darwin

  [ "$status" -eq 1 ]
  [[ "$output" == *"timed out after 120s"* ]]
  [ "$(cat "$MAINT_MUTATION_LOG")" = \
    "bounded:120:$TEST_MOCK_BIN/brew update" ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: Darwin Homebrew fails closed without its askpass guard" {
  cat <<'EOF' > "$TEST_MOCK_BIN/brew"
#!/usr/bin/env bash
printf 'unexpected-brew %s\n' "$*" >> "$MAINT_MUTATION_LOG"
exit 97
EOF
  chmod +x "$TEST_MOCK_BIN/brew"

  prepare_brew_review_fixture

  run run_maintenance_zsh '
    _sys_brew_askpass_program() {
      print -r -- "askpass:unavailable" >> "$MAINT_MUTATION_LOG"
      return 1
    }
    update-brew --yes
  ' brew unavailable darwin

  [ "$status" -eq 1 ]
  [ "$(cat "$MAINT_MUTATION_LOG")" = "askpass:unavailable" ]
  [[ "$output" == *"askpass guard is unavailable"* ]]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: the askpass guard prefers a root-vouched /usr/bin/false" {
  run run_maintenance_zsh '
    _sys_brew_askpass_trusted_false() { [[ "$1" == /usr/bin/false ]]; }
    _sys_brew_askpass_program || return 97
    print -r -- "askpass:$REPLY"
    _sys_brew_askpass_release "$REPLY" || return 96
  '

  [ "$status" -eq 0 ]
  [ "$output" = "askpass:/usr/bin/false" ]

  # The validator itself refuses a program root does not own.
  printf '#!/bin/sh\nexit 1\n' > "$TEST_TEMP_DIR/false"
  chmod +x "$TEST_TEMP_DIR/false"
  run run_maintenance_zsh '
    _sys_brew_askpass_trusted_false "$TEST_TEMP_DIR/false"
  '
  if (( EUID == 0 )); then
    [ "$status" -eq 0 ]
  else
    [ "$status" -eq 1 ]
  fi
}

@test "sys maintenance: a private failing askpass replaces an unverifiable /usr/bin/false" {
  run run_maintenance_zsh '
    _sys_brew_askpass_trusted_false() { return 1; }
    _sys_brew_askpass_program || return 97
    local askpass="$REPLY"
    [[ "$askpass" == "$TMPDIR"/zdx-sys-askpass.*/false-askpass ]] || return 96
    [[ "$(<"$askpass")" == "#!/bin/sh"$'"'"'\n'"'"'"exit 1" ]] || return 95
    zmodload -F zsh/stat b:zstat || return 99
    local -A askpass_state=()
    zstat -LH askpass_state -- "$askpass" || return 94
    (( (askpass_state[mode] & 8#777) == 8#700 \
      && askpass_state[uid] == EUID && askpass_state[nlink] == 1 )) \
      || return 93
    "$askpass" </dev/null && return 92
    _sys_brew_askpass_release "$askpass" || return 91
    [[ ! -e "$askpass" && ! -e "${askpass:h}" ]] || return 90
    print -r -- "released"
  '

  [ "$status" -eq 0 ]
  [ "$output" = "released" ]
}

@test "sys maintenance: Darwin Homebrew uses and removes the private askpass fallback" {
  cat <<'EOF' > "$TEST_MOCK_BIN/brew"
#!/usr/bin/env bash
printf 'brew %s askpass=%s\n' "$1" "${SUDO_ASKPASS-unset}" \
  >> "$MAINT_MUTATION_LOG"
exit 0
EOF
  chmod +x "$TEST_MOCK_BIN/brew"

  prepare_brew_review_fixture

  run run_maintenance_zsh '
    _sys_brew_askpass_trusted_false() { return 1; }
    update-brew --yes || return $?
    local -a leftovers=("$TMPDIR"/zdx-sys-askpass.*(N))
    (( ${#leftovers} == 0 )) || return 96
  ' brew unavailable darwin

  [ "$status" -eq 0 ]
  [ "$(wc -l < "$MAINT_MUTATION_LOG")" -eq 5 ]
  local askpass_path
  askpass_path=$(sed -n '1s/.* askpass=//p' "$MAINT_MUTATION_LOG")
  [[ "$askpass_path" == "$TMPDIR"/zdx-sys-askpass.*/false-askpass ]]
  [ "$(grep -c -- " askpass=$askpass_path\$" "$MAINT_MUTATION_LOG")" -eq 5 ]
  [ ! -e "$askpass_path" ]
  assert_no_privilege_network_or_signal

  # Without a validated temporary root there is no fallback, so Homebrew is
  # refused before its first read, and the refusal names the root.
  : > "$MAINT_MUTATION_LOG"
  mkdir -p "$TEST_TEMP_DIR/shared-tmp"
  chmod 777 "$TEST_TEMP_DIR/shared-tmp"
  run run_maintenance_zsh '
    _sys_brew_askpass_trusted_false() { return 1; }
    TMPDIR="$TEST_TEMP_DIR/shared-tmp" update-brew --yes
  ' brew unavailable darwin

  [ "$status" -eq 1 ]
  [[ "$output" == *"TMPDIR must be an owner-private or root-owned sticky directory"* ]]
  [ ! -s "$MAINT_MUTATION_LOG" ]

  # A later temporary-root change must still reach the askpass refusal after
  # successful executable checks. Preserve both real validation services.
  run run_maintenance_zsh '
    _sys_brew_askpass_trusted_false() { return 1; }
    local -i _maint_after_consent=0
    functions[_maint_native_owner_authorize]="${functions[_sys_update_owner_authorize]}"
    functions[_maint_native_homebrew_prefix]="${functions[_sys_update_homebrew_prefix]}"
    _sys_update_owner_authorize() {
      _maint_native_owner_authorize "$@" || return
      _maint_after_consent=1
    }
    _sys_update_homebrew_prefix() {
      _maint_native_homebrew_prefix "$@" || return
      (( ! _maint_after_consent )) || TMPDIR="$TEST_TEMP_DIR/shared-tmp"
      return 0
    }
    update-brew --yes
  ' brew unavailable darwin
  [ "$status" -eq 1 ]
  [[ "$output" == *"askpass guard is unavailable"* ]]
  [ ! -s "$MAINT_MUTATION_LOG" ]
}

@test "sys maintenance: Linuxbrew skips askpass and upgrades with no-ask" {
  cat <<'EOF' > "$TEST_MOCK_BIN/brew"
#!/usr/bin/env bash
unexpected_input=""
if IFS= read -r unexpected_input; then
  printf 'unexpected-input:%s\n' "$unexpected_input" >> "$MAINT_MUTATION_LOG"
  exit 98
fi
{
  printf 'brew'
  printf ' %q' "$@"
  printf ' | curl=%s analytics=%s auto=%s askpass=%s\n' \
    "${HOMEBREW_CURL_RETRIES-unset}" \
    "${HOMEBREW_NO_ANALYTICS-unset}" \
    "${HOMEBREW_NO_AUTO_UPDATE-unset}" \
    "${SUDO_ASKPASS-unset}"
} >> "$MAINT_MUTATION_LOG"
exit 0
EOF
  chmod +x "$TEST_MOCK_BIN/brew"

  export HOMEBREW_CURL_RETRIES=99
  export HOMEBREW_NO_ANALYTICS=0
  export HOMEBREW_NO_AUTO_UPDATE=1
  export SUDO_ASKPASS="$TEST_TEMP_DIR/host-askpass"

  prepare_brew_review_fixture

  run run_maintenance_zsh '
    brew() {
      print -r -- "unexpected:brew-function:$*" >> "$MAINT_MUTATION_LOG"
      return 97
    }
    env() {
      print -r -- "unexpected:env-function:$*" >> "$MAINT_MUTATION_LOG"
      return 97
    }
    _sys_brew_askpass_program() {
      print -r -- "unexpected:askpass-guard" >> "$MAINT_MUTATION_LOG"
      return 97
    }
    update-brew --yes <<< "untrusted-brew-input"
  ' brew

  [ "$status" -eq 0 ]
  [ "$(cat "$MAINT_MUTATION_LOG")" = \
    $'brew update | curl=0 analytics=1 auto=unset askpass=unset\nbrew outdated --quiet | curl=0 analytics=1 auto=1 askpass=unset\nbrew upgrade --no-ask | curl=0 analytics=1 auto=1 askpass=unset\nbrew autoremove | curl=0 analytics=1 auto=1 askpass=unset\nbrew cleanup | curl=0 analytics=1 auto=1 askpass=unset' ]
  [[ "$output" == *"Homebrew is up to date; no outdated formulae or casks were found."* ]]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: every update-brew phase omits Homebrew's environment hints" {
  cat <<'EOF' > "$TEST_MOCK_BIN/brew"
#!/usr/bin/env bash
printf 'brew %s | hints=%s\n' "$*" "${HOMEBREW_NO_ENV_HINTS-unset}" \
  >> "$MAINT_MUTATION_LOG"
exit 0
EOF
  chmod +x "$TEST_MOCK_BIN/brew"
  export HOMEBREW_NO_ENV_HINTS=0

  prepare_brew_review_fixture

  run run_maintenance_zsh 'update-brew --yes' brew

  [ "$status" -eq 0 ]
  [ "$(cat "$MAINT_MUTATION_LOG")" = \
    $'brew update | hints=1\nbrew outdated --quiet | hints=1\nbrew upgrade --no-ask | hints=1\nbrew autoremove | hints=1\nbrew cleanup | hints=1' ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: the update-brew review runs under the policy of its phases" {
  mkdir -p "$HOME/homebrew"
  cat <<'EOF' > "$TEST_MOCK_BIN/brew"
#!/usr/bin/env bash
printf '%s | curl=%s analytics=%s hints=%s askpass=%s\n' "$*" \
  "${HOMEBREW_CURL_RETRIES-unset}" "${HOMEBREW_NO_ANALYTICS-unset}" \
  "${HOMEBREW_NO_ENV_HINTS-unset}" "${SUDO_ASKPASS-unset}" \
  >> "$MAINT_MUTATION_LOG"
case "$*" in
  --version) printf 'Homebrew 6.0.0\n' ;;
  --prefix) printf '%s/homebrew\n' "$HOME" ;;
esac
EOF
  chmod +x "$TEST_MOCK_BIN/brew"
  export SUDO_ASKPASS="$TEST_TEMP_DIR/host-askpass"

  run run_maintenance_zsh 'update-brew --dry-run' brew unavailable darwin

  [ "$status" -eq 0 ]
  [ "$(cut -d '|' -f 1 "$MAINT_MUTATION_LOG")" = \
    $'--version \n--prefix \nautoremove --dry-run \ncleanup --dry-run ' ]
  [ "$(cut -d '|' -f 2 "$MAINT_MUTATION_LOG" | sort -u)" = \
    " curl=0 analytics=1 hints=1 askpass=unset" ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: Homebrew-owned AWS and Starship upgrades use no-ask" {
  export MAINT_OWNED_BREW_PREFIX="$HOME/homebrew"
  mkdir -p "$MAINT_OWNED_BREW_PREFIX/Cellar/awscli/2.15.0/libexec/bin" \
    "$MAINT_OWNED_BREW_PREFIX/Cellar/starship/1.2.3/bin" \
    "$MAINT_OWNED_BREW_PREFIX/bin"
  cat <<'EOF' > "$TEST_MOCK_BIN/brew"
#!/usr/bin/env bash
case "$*" in
  --version) printf 'Homebrew 4.5.0\n' ;;
  --prefix) printf '%s\n' "$MAINT_OWNED_BREW_PREFIX" ;;
  'list awscli'|'list starship') exit 0 ;;
  'upgrade --no-ask awscli'|'upgrade --no-ask starship')
    printf '%s\n' "$*" >> "$MAINT_MUTATION_LOG"
    [[ "$3" != awscli ]] || : > "$HOME/awscli-upgraded"
    ;;
  *) exit 97 ;;
esac
EOF
  chmod +x "$TEST_MOCK_BIN/brew"
  cat <<'EOF' > "$MAINT_OWNED_BREW_PREFIX/Cellar/awscli/2.15.0/libexec/bin/aws"
#!/usr/bin/env bash
if [[ -e "$HOME/awscli-upgraded" ]]; then
  printf '%s\n' 'aws-cli/2.16.0 Python/3.12.0 Linux/6.8 exe/x86_64'
else
  printf '%s\n' 'aws-cli/2.15.0 Python/3.12.0 Linux/6.8 exe/x86_64'
fi
EOF
  cp "$TEST_MOCK_BIN/starship" \
    "$MAINT_OWNED_BREW_PREFIX/Cellar/starship/1.2.3/bin/starship"
  chmod -- 700 "$MAINT_OWNED_BREW_PREFIX/Cellar/awscli/2.15.0/libexec/bin/aws" \
    "$MAINT_OWNED_BREW_PREFIX/Cellar/starship/1.2.3/bin/starship"
  ln -s ../Cellar/awscli/2.15.0/libexec/bin/aws "$MAINT_OWNED_BREW_PREFIX/bin/aws"
  ln -s ../Cellar/starship/1.2.3/bin/starship "$MAINT_OWNED_BREW_PREFIX/bin/starship"

  run run_maintenance_zsh '
    path=("$MAINT_OWNED_BREW_PREFIX/bin" $path)
    update-awscli --yes || return $?
    update-starship --yes
  ' brew

  [ "$status" -eq 0 ]
  [ "$(cat "$MAINT_MUTATION_LOG")" = \
    $'upgrade --no-ask awscli\nupgrade --no-ask starship' ]
  # Version evidence separates a real upgrade from an unchanged formula.
  [[ "$output" == *"AWS CLI updated through Homebrew: 2.15.0 → 2.16.0."* ]]
  [[ "$output" == *"Starship is already up to date (1.2.3)."* ]]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: a Homebrew uv formula does not hide the active user uv" {
  export MOCK_UV_BREW_PREFIX="$TEST_TEMP_DIR/homebrew"
  mkdir -p \
    "$MOCK_UV_BREW_PREFIX/Cellar/uv/9.9.9/bin" \
    "$MOCK_UV_BREW_PREFIX/bin" \
    "$HOME/.local/bin"

  cat <<'EOF' > "$TEST_MOCK_BIN/brew"
#!/usr/bin/env bash
set -u
case "$*" in
  "--prefix") printf '%s\n' "$MOCK_UV_BREW_PREFIX" ;;
  *) exit 97 ;;
esac
EOF
  chmod +x "$TEST_MOCK_BIN/brew"

  cat <<'EOF' > "$MOCK_UV_BREW_PREFIX/Cellar/uv/9.9.9/bin/uv"
#!/usr/bin/env bash
printf 'unexpected-brew-uv:%s\n' "$*" >> "$MAINT_MUTATION_LOG"
exit 97
EOF
  chmod +x "$MOCK_UV_BREW_PREFIX/Cellar/uv/9.9.9/bin/uv"
  ln -s \
    "$MOCK_UV_BREW_PREFIX/Cellar/uv/9.9.9/bin/uv" \
    "$MOCK_UV_BREW_PREFIX/bin/uv"

  cat <<'EOF' > "$HOME/.local/bin/uv"
#!/usr/bin/env bash
set -u
if [[ "${1:-}" == "--version" ]]; then
  printf '%s\n' 'uv 1.2.3'
  exit 0
fi
printf 'user-uv:%s | retries=%s\n' \
  "$*" "${UV_HTTP_RETRIES-unset}" >> "$MAINT_MUTATION_LOG"
[[ "$*" == "self update" ]]
EOF
  chmod +x "$HOME/.local/bin/uv"
  # The standalone installer's receipt for the copy in ~/.local/bin.
  mkdir -p "$HOME/.config/uv"
  printf '{"install_prefix":"%s"}\n' "$HOME/.local/bin" > "$HOME/.config/uv/uv-receipt.json"

  run run_maintenance_zsh '
    PATH="$HOME/.local/bin:$MOCK_UV_BREW_PREFIX/bin:$PATH"
    update-uv-system || return $?
    _sys_step_applies update-uv-system || return 97
    print -r -- "applicable:user-uv" >> "$MAINT_MUTATION_LOG"
  '

  [ "$status" -eq 0 ]
  [ "$(cat "$MAINT_MUTATION_LOG")" = \
    $'user-uv:self update | retries=0\napplicable:user-uv' ]
  [[ "$output" == *"uv is already up to date (1.2.3)."* ]]
  [[ "$output" != *"managed by Homebrew"* ]]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: only the active Homebrew uv is assigned to update-brew" {
  export MOCK_UV_BREW_PREFIX="$TEST_TEMP_DIR/homebrew"
  mkdir -p \
    "$MOCK_UV_BREW_PREFIX/Cellar/uv/9.9.9/bin" \
    "$MOCK_UV_BREW_PREFIX/bin"

  cat <<'EOF' > "$TEST_MOCK_BIN/brew"
#!/usr/bin/env bash
set -u
case "$*" in
  "--prefix") printf '%s\n' "$MOCK_UV_BREW_PREFIX" ;;
  "upgrade --no-ask uv")
    printf 'brew:%s\n' "$*" >> "$MAINT_MUTATION_LOG"
    ;;
  *) exit 97 ;;
esac
EOF
  chmod +x "$TEST_MOCK_BIN/brew"

  cat <<'EOF' > "$MOCK_UV_BREW_PREFIX/Cellar/uv/9.9.9/bin/uv"
#!/usr/bin/env bash
set -u
if [[ "${1:-}" == "--version" ]]; then
  printf '%s\n' 'uv 9.9.9'
  exit 0
fi
printf 'unexpected-self-update:%s\n' "$*" >> "$MAINT_MUTATION_LOG"
exit 97
EOF
  chmod +x "$MOCK_UV_BREW_PREFIX/Cellar/uv/9.9.9/bin/uv"
  ln -s \
    "$MOCK_UV_BREW_PREFIX/Cellar/uv/9.9.9/bin/uv" \
    "$MOCK_UV_BREW_PREFIX/bin/uv"

  run run_maintenance_zsh '
    PATH="$MOCK_UV_BREW_PREFIX/bin:$PATH"
    update-uv-system || return $?
    if _sys_step_applies update-uv-system; then
      print -r -- "unexpected:applicable" >> "$MAINT_MUTATION_LOG"
      return 97
    fi
  '

  [ "$status" -eq 0 ]
  [ "$(cat "$MAINT_MUTATION_LOG")" = 'brew:upgrade --no-ask uv' ]
  [[ "$output" == \
    *"The active uv executable is managed by Homebrew"* ]]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: retry-controlled logged updates bypass an env function" {
  export MAINT_UV_NONOWNER_PREFIX="$TEST_TEMP_DIR/unrelated-homebrew"
  mkdir -m 700 "$MAINT_UV_NONOWNER_PREFIX"
  mkdir -p "$HOME/.config/uv"
  printf '{"install_prefix":"%s"}\n' "$TEST_MOCK_BIN" > "$HOME/.config/uv/uv-receipt.json"
  local controlled_tool
  for controlled_tool in uv pipx rustup; do
    cat <<'EOF' > "$TEST_MOCK_BIN/$controlled_tool"
#!/usr/bin/env bash
set -u

tool_name="${0##*/}"
if [[ "$tool_name" == "uv" && "${1:-}" == "--version" ]]; then
  printf '%s\n' 'uv 1.2.3'
  exit 0
fi
# The pipx inventory is a read-only probe, recorded apart from mutations.
if [[ "$tool_name" == "pipx" && "$*" == "list --short" ]]; then
  printf 'pipx %s | pip-input=%s\n' "$*" "${PIP_NO_INPUT-unset}" \
    >> "$MAINT_PROBE_LOG"
  if [[ -e "$HOME/pipx-upgraded" ]]; then
    printf '%s\n' 'black 24.2.0' 'ruff 0.6.0'
  else
    printf '%s\n' 'black 24.1.0' 'ruff 0.6.0'
  fi
  exit 0
fi
{
  printf '%s %s' "$tool_name" "$*"
  printf ' | uv=%s pip-input=%s pip-retries=%s rust=%s\n' \
    "${UV_HTTP_RETRIES-unset}" \
    "${PIP_NO_INPUT-unset}" \
    "${PIP_RETRIES-unset}" \
    "${RUSTUP_MAX_RETRIES-unset}"
} >> "$MAINT_MUTATION_LOG"
: > "$HOME/$tool_name-upgraded"
exit 0
EOF
    chmod +x "$TEST_MOCK_BIN/$controlled_tool"
  done
  cat <<'EOF' > "$TEST_MOCK_BIN/rustc"
#!/usr/bin/env bash
if [[ -e "$HOME/rustup-upgraded" ]]; then
  printf '%s\n' 'rustc 1.81.0 (eeb90cda1 2024-09-04)'
else
  printf '%s\n' 'rustc 1.80.0 (051478957 2024-07-21)'
fi
EOF
  chmod +x "$TEST_MOCK_BIN/rustc"
  cat <<'EOF' > "$TEST_MOCK_BIN/brew"
#!/usr/bin/env bash
[[ "$*" == --prefix ]] || exit 97
printf '%s\n' "$MAINT_UV_NONOWNER_PREFIX"
EOF
  chmod +x "$TEST_MOCK_BIN/brew"

  run run_maintenance_zsh '
    env() {
      print -r -- "unexpected:env-function:$*" >> "$MAINT_MUTATION_LOG"
      return 97
    }

    update-uv-system || return $?
    update-pipx || return $?
    update-rust
  '

  [ "$status" -eq 0 ]
  [ "$(cat "$MAINT_MUTATION_LOG")" = \
    $'uv self update | uv=0 pip-input=unset pip-retries=unset rust=unset\npipx upgrade-all | uv=unset pip-input=1 pip-retries=0 rust=unset\nrustup update | uv=unset pip-input=unset pip-retries=unset rust=0' ]
  [ "$(grep -c '^pipx list --short | pip-input=1$' "$MAINT_PROBE_LOG")" -eq 2 ]
  [[ "$output" == *"uv is already up to date (1.2.3)."* ]]
  [[ "$output" == \
    *"pipx applications updated: 1 of 2 applications (black)."* ]]
  [[ "$output" == *"Rust (rustc) updated: 1.80.0 → 1.81.0."* ]]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: aggregate remote-code modes are mutually exclusive" {
  run run_maintenance_zsh '
    _sys_capabilities_refresh_for_command() {
      print -r -- "unexpected-capability-probe" >> "$MAINT_MUTATION_LOG"
      return 99
    }
    update-system --safe-only --include-remote-code --yes
  '

  [ "$status" -eq 2 ]
  [[ "$output" == *"cannot be combined"* ]]
  [ ! -s "$MAINT_MUTATION_LOG" ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: Homebrew ownership deduplicates aggregate tool steps" {
  export MOCK_UV_BREW_PREFIX="$TEST_TEMP_DIR/homebrew"
  mkdir -p "$MOCK_UV_BREW_PREFIX/Cellar/uv/9.9.9/bin"
  cat <<'EOF' > "$TEST_MOCK_BIN/brew"
#!/usr/bin/env bash
{
  printf 'brew'
  printf ' %q' "$@"
  printf '\n'
} >> "$MAINT_PROBE_LOG"
if [[ "$*" == "--prefix" ]]; then
  printf '%s\n' "$MOCK_UV_BREW_PREFIX"
  exit 0
fi
[[ "${1:-}" == "list" ]]
EOF
  chmod +x "$TEST_MOCK_BIN/brew"

  cat <<'EOF' > "$MOCK_UV_BREW_PREFIX/Cellar/uv/9.9.9/bin/uv"
#!/usr/bin/env bash
exit 97
EOF
  chmod +x "$MOCK_UV_BREW_PREFIX/Cellar/uv/9.9.9/bin/uv"
  ln -s "$MOCK_UV_BREW_PREFIX/Cellar/uv/9.9.9/bin/uv" \
    "$TEST_MOCK_BIN/uv"
  local cask_bin="$MOCK_UV_BREW_PREFIX/Caskroom/gcloud-cli/500.0.0/google-cloud-sdk/bin"
  mkdir -p "$cask_bin"
  printf '#!/usr/bin/env bash\nexit 97\n' > "$cask_bin/gcloud"
  chmod +x "$cask_bin/gcloud"
  ln -sf "$cask_bin/gcloud" "$TEST_MOCK_BIN/gcloud"

  local update_step
  for update_step in \
    update-awscli \
    update-starship \
    update-fzf \
    update-uv-system \
    update-gcloud; do
    run run_maintenance_zsh "_sys_step_applies $update_step" brew
    [ "$status" -eq 1 ]
  done

  run run_maintenance_zsh "_sys_step_applies update-brew" brew
  [ "$status" -eq 0 ]
  [ ! -s "$MAINT_MUTATION_LOG" ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: gcloud ownership follows the active executable" {
  local brew_prefix="$TEST_TEMP_DIR/homebrew"
  export MOCK_GCLOUD_BREW_PREFIX="$brew_prefix"
  cat <<'EOF' > "$TEST_MOCK_BIN/brew"
#!/usr/bin/env bash
if [[ "$*" == "--prefix" ]]; then
  printf '%s\n' "$MOCK_GCLOUD_BREW_PREFIX"
  exit 0
fi
printf 'unexpected-brew %s\n' "$*" >> "$MAINT_MUTATION_LOG"
exit 97
EOF
  chmod +x "$TEST_MOCK_BIN/brew"
  local gcloud_script
  gcloud_script=$'#!/usr/bin/env bash\nprintf \'gcloud %s\\n\' "$*" >> "$MAINT_MUTATION_LOG"\n[[ "$1" == version ]] && printf \'%s\\n\' \'Google Cloud SDK 500.0.0\'\nexit 0\n'

  local cask sdk_bin
  for cask in gcloud-cli google-cloud-sdk; do
    sdk_bin="$brew_prefix/Caskroom/$cask/500.0.0/google-cloud-sdk/bin"
    mkdir -p "$sdk_bin"
    printf '%s' "$gcloud_script" > "$sdk_bin/gcloud"
    chmod +x "$sdk_bin/gcloud"
    rm -f "${TEST_MOCK_BIN:?}/gcloud"
    ln -s "$sdk_bin/gcloud" "$TEST_MOCK_BIN/gcloud"

    run run_maintenance_zsh '_sys_step_applies update-gcloud' brew
    [ "$status" -eq 1 ]
    run run_maintenance_zsh 'update-gcloud' brew
    [ "$status" -eq 0 ]
    [[ "$output" == *"Managed by Homebrew — use update-brew instead."* ]]
  done

  # The cask's share/google-cloud-sdk link on PATH is the same installation.
  rm -f "${TEST_MOCK_BIN:?}/gcloud"
  mkdir -p "$brew_prefix/share"
  ln -s "$brew_prefix/Caskroom/gcloud-cli/500.0.0/google-cloud-sdk" \
    "$brew_prefix/share/google-cloud-sdk"
  run run_maintenance_zsh '
    PATH="$TEST_MOCK_BIN:$MOCK_GCLOUD_BREW_PREFIX/share/google-cloud-sdk/bin:$PATH"
    _sys_step_applies update-gcloud
  ' brew
  [ "$status" -eq 1 ]

  # The google-cloud-cli APT package owns only the SDK it installed.
  mkdir -p "$TEST_TEMP_DIR/usr-lib-sdk/bin"
  printf '%s' "$gcloud_script" > "$TEST_TEMP_DIR/usr-lib-sdk/bin/gcloud"
  chmod +x "$TEST_TEMP_DIR/usr-lib-sdk/bin/gcloud"
  run run_maintenance_zsh '
    PATH="$TEST_TEMP_DIR/usr-lib-sdk/bin:$TEST_MOCK_BIN:$PATH"
    _sys_gcloud_apt_root() { REPLY="$TEST_TEMP_DIR/usr-lib-sdk"; }
    export MAINT_OWNER_PACKAGES=google-cloud-cli
    _sys_step_applies update-gcloud && return 96
    update-gcloud
  ' brew
  [ "$status" -eq 0 ]
  [[ "$output" == *"Managed by APT — use update-apt instead."* ]]

  # A self-managed SDK earlier in PATH owns the command even with a cask
  # or the APT package installed.
  mkdir -p "$HOME/google-cloud-sdk/bin"
  printf '%s' "$gcloud_script" > "$HOME/google-cloud-sdk/bin/gcloud"
  chmod +x "$HOME/google-cloud-sdk/bin/gcloud"
  run run_maintenance_zsh '
    PATH="$HOME/google-cloud-sdk/bin:$TEST_MOCK_BIN:$PATH"
    export MAINT_OWNER_PACKAGES=google-cloud-cli
    _sys_step_applies update-gcloud || return 96
    update-gcloud
  ' brew
  [ "$status" -eq 0 ]
  grep -Fxq -- 'gcloud components update --quiet' "$MAINT_MUTATION_LOG"
  ! grep -q '^unexpected-brew' "$MAINT_MUTATION_LOG" || false
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: WSL tool steps never select a Windows executable" {
  local windows_bin="$TEST_TEMP_DIR/mnt/c/Users/zdx/AppData/Local/Google/Cloud SDK/google-cloud-sdk/bin"
  export WINDOWS_BIN="$windows_bin"
  mkdir -p "$windows_bin"
  local tool
  for tool in gcloud pipx rustup brew; do
    printf '#!/usr/bin/env bash\nprintf "windows-%s %%s\\n" "$*" >> "$MAINT_MUTATION_LOG"\n' \
      "$tool" > "$windows_bin/$tool"
    chmod 777 "$windows_bin/$tool"
    rm -f "${TEST_MOCK_BIN:?}/${tool:?}"
  done

  run run_maintenance_zsh '
    _SYS_CAPABILITIES[environment]=wsl
    _sys_wsl_drive_root() { REPLY="$TEST_TEMP_DIR/mnt"; }
    PATH="$TEST_MOCK_BIN:$WINDOWS_BIN"
    local step
    for step in update-gcloud update-pipx update-rust update-brew; do
      _sys_step_applies "$step" && print -r -- "applies:$step"
    done
    update-gcloud || return 96
    update-pipx || return 95
    update-rust || return 94
    update-brew --yes || return 93
    _sys_tool_program gcloud
    print -r -- "resolver:$?:${reply[1]}"
  '

  [ "$status" -eq 0 ]
  [[ "$output" != *"applies:"* ]]
  [[ "$output" == *"gcloud resolves to a Windows executable"* ]]
  [[ "$output" == *"pipx resolves to a Windows executable"* ]]
  [[ "$output" == *"rustup resolves to a Windows executable"* ]]
  [[ "$output" == *"Homebrew resolves to a Windows executable"* ]]
  [[ "$output" == *"resolver:3:Windows executable"* ]]
  [ ! -s "$MAINT_MUTATION_LOG" ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: a world-writable tool executable is refused as blocked" {
  local tool
  for tool in gcloud brew; do
    cat <<'EOF' > "$TEST_MOCK_BIN/$tool"
#!/usr/bin/env bash
printf '%s %s\n' "${0##*/}" "$*" >> "$MAINT_MUTATION_LOG"
EOF
    chmod 777 "$TEST_MOCK_BIN/$tool"
  done

  run run_maintenance_zsh '
    _sys_step_applies update-gcloud && print -r -- "applies:update-gcloud"
    _sys_step_exec update-gcloud
    print -r -- "step:$?:${reply[1]}:${reply[2]}"
    _sys_step_applies update-brew && print -r -- "applies:update-brew"
    _sys_step_exec update-brew --yes
    print -r -- "brew-step:$?:${reply[1]}:${reply[2]}"
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"applies:update-gcloud"* ]]
  [[ "$output" == *"Refusing the world-writable gcloud executable"* ]]
  [[ "$output" == *"step:1:blocked:world-writable executable"* ]]
  [[ "$output" == *"applies:update-brew"* ]]
  [[ "$output" == *"Refusing the world-writable Homebrew executable"* ]]
  [[ "$output" == *"brew-step:1:blocked:world-writable executable"* ]]
  [ ! -s "$MAINT_MUTATION_LOG" ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: a brew shell function is not an installed Homebrew" {
  rm -f "${TEST_MOCK_BIN:?}/brew"
  run run_maintenance_zsh '
    PATH="$TEST_MOCK_BIN:/usr/bin:/bin"
    brew() { print -r -- "brew-function $*" >> "$MAINT_MUTATION_LOG"; }
    _sys_step_applies update-brew && print -r -- "applies:update-brew"
    update-brew --yes
  '

  [ "$status" -eq 0 ]
  [[ "$output" != *"applies:"* ]]
  [[ "$output" == *"Homebrew not installed, skipping."* ]]
  [ ! -s "$MAINT_MUTATION_LOG" ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: platform commands share one not-applicable contract" {
  local command_name
  for command_name in update-apt update-snap clean-journal clean-snaps; do
    run run_maintenance_zsh "$command_name" brew unavailable darwin
    [ "$status" -eq 1 ]
    [[ "$output" == *"$command_name is not applicable on this host: "* ]]
    [[ "$output" != *"════"* ]]
  done

  run run_maintenance_zsh '
    local command_name
    for command_name in update-apt update-snap clean-journal clean-snaps; do
      _sys_step_exec "$command_name"
      print -r -- "$command_name:$?:${reply[1]}:${reply[2]}"
    done
  ' brew unavailable darwin

  [ "$status" -eq 0 ]
  [[ "$output" == *"update-apt:0:skipped:not applicable (APT is not the active package manager)"* ]]
  [[ "$output" == *"update-snap:0:skipped:not applicable (Snap is not installed)"* \
    || "$output" == *"update-snap:0:skipped:not applicable (snapd is not running)"* ]]
  [[ "$output" == *"clean-journal:0:skipped:not applicable (the systemd journal is not active)"* ]]
  [[ "$output" == *"clean-snaps:0:skipped:not applicable (Snap is not installed)"* \
    || "$output" == *"clean-snaps:0:skipped:not applicable (snapd is not running)"* ]]

  run run_maintenance_zsh '
    update-apt --help && clean-journal --help && update-snap --bogus
  ' brew unavailable darwin
  [ "$status" -eq 2 ]
  [[ "$output" != *"not applicable"* ]]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: the pip cache probe uses pip3 or python3 -m pip" {
  mkdir -p "$HOME/.cache/pip/http"
  cat <<'EOF' > "$TEST_MOCK_BIN/pip3"
#!/usr/bin/env bash
case "$*" in
  "cache dir") printf '%s\n' "$HOME/.cache/pip" ;;
  "cache purge")
    printf 'pip3 cache purge PIP_CACHE_DIR=%s\n' "$PIP_CACHE_DIR" \
      >> "$MAINT_MUTATION_LOG"
    ;;
  *) exit 97 ;;
esac
EOF
  chmod +x "$TEST_MOCK_BIN/pip3"

  run run_maintenance_zsh "$(hide_cleanup_tools_except pip3)
    clean-system --quick --yes
  "

  [ "$status" -eq 0 ]
  [[ "$output" == *"pip cache"*"~/.cache/pip"* ]]
  [[ "$output" == *"\$ pip3 cache purge"* ]]
  [ "$(cat "$MAINT_MUTATION_LOG")" = \
    "pip3 cache purge PIP_CACHE_DIR=$HOME/.cache/pip" ]

  : > "$MAINT_MUTATION_LOG"
  rm -f "${TEST_MOCK_BIN:?}/pip3"
  cat <<'EOF' > "$TEST_MOCK_BIN/python3"
#!/usr/bin/env bash
case "$*" in
  "-m pip --version") printf '%s\n' 'pip 24.0' ;;
  "-m pip cache dir") printf '%s\n' "$HOME/.cache/pip" ;;
  "-m pip cache purge")
    printf 'python3 -m pip cache purge PIP_CACHE_DIR=%s\n' "$PIP_CACHE_DIR" \
      >> "$MAINT_MUTATION_LOG"
    ;;
  *) exit 97 ;;
esac
EOF
  chmod +x "$TEST_MOCK_BIN/python3"

  run run_maintenance_zsh "$(hide_cleanup_tools_except python3)
    clean-system --quick --yes
  "

  [ "$status" -eq 0 ]
  [[ "$output" == *"\$ python3 -m pip cache purge"* ]]
  [ "$(cat "$MAINT_MUTATION_LOG")" = \
    "python3 -m pip cache purge PIP_CACHE_DIR=$HOME/.cache/pip" ]

  # A python3 without the pip module is no pip cache and no warning.
  printf '#!/usr/bin/env bash\nexit 1\n' > "$TEST_MOCK_BIN/python3"
  run run_maintenance_zsh "$(hide_cleanup_tools_except python3)
    clean-system --quick --dry-run
  "
  [ "$status" -eq 0 ]
  [[ "$output" != *"pip cache"* ]]
  [[ "$output" != *"Skipping"* ]]
  assert_no_privilege_network_or_signal
}

# Shadows python3 with a real interpreter in a sandbox venv without pip: it
# keeps the import semantics of python3 -m, while no real pip exists for a
# cleanup to reach. Python writes no bytecode, so the host interpreter's
# files are never touched, and PYTHONPATH and PYTHONHOME are dropped. Status 1
# without python3 or its venv module.
make_python3_without_pip() {
  local real_python venv="$TEST_TEMP_DIR/python-without-pip"
  real_python=$(_zdx_test_python_path) || return 1
  "$real_python" -I -B -m venv --without-pip "$venv" \
    >/dev/null 2>&1 || return 1
  cat <<EOF > "$TEST_MOCK_BIN/python3"
#!/usr/bin/env bash
exec env -u PYTHONPATH -u PYTHONHOME PYTHONDONTWRITEBYTECODE=1 \
  "$venv/bin/python3" "\$@"
EOF
  chmod +x "$TEST_MOCK_BIN/python3"
}

# Plants pip code in <dir> that appends each run to PIP_PLANT_MARKER and
# answers like pip, so a cleanup that imported it would also plan and purge
# the pip cache: <dir>/pip.py, or with --package <dir>/pip/__main__.py.
# Usage: plant_pip_code <dir> [--package]
plant_pip_code() {
  local target="$1/pip.py"
  mkdir -p "$1"
  if [[ "${2:-}" == --package ]]; then
    mkdir -p "$1/pip"
    : > "$1/pip/__init__.py"
    target="$1/pip/__main__.py"
  fi
  cat <<'EOF' > "$target"
import os
import sys

with open(os.environ["PIP_PLANT_MARKER"], "a") as marker:
    marker.write("planted pip code ran: %s\n" % " ".join(sys.argv[1:]))
if sys.argv[1:] == ["cache", "dir"]:
    print(os.path.join(os.environ["HOME"], ".cache", "pip"))
else:
    print("pip 99.0 from planted code")
EOF
}

@test "sys maintenance: pip probes and purge never import pip code from the working directory" {
  unset PYTHONSAFEPATH
  export PYTHONDONTWRITEBYTECODE=1
  make_python3_without_pip || skip "python3 with its venv module is required"
  export PIP_PLANT_MARKER="$TEST_TEMP_DIR/planted-pip.log"
  local module_dir="$HOME/workspaces/github/attacker/module"
  local package_dir="$HOME/workspaces/github/attacker/package"
  plant_pip_code "$module_dir"
  plant_pip_code "$package_dir" --package
  mkdir -p "$HOME/.cache/pip/http"
  printf '%s\n' keep > "$HOME/.cache/pip/http/entry"

  # Control: python3 -m pip run inside either directory imports the plant.
  local dir mode
  for dir in "$module_dir" "$package_dir"; do
    (cd "$dir" && "$TEST_MOCK_BIN/python3" -m pip --version) >/dev/null
  done
  [ "$(grep -c -F 'planted pip code ran: --version' "$PIP_PLANT_MARKER")" -eq 2 ]
  rm -f "$PIP_PLANT_MARKER"

  for dir in "$module_dir" "$package_dir"; do
    for mode in --dry-run --yes; do
      export PIP_PLANT_DIR="$dir" PIP_PLANT_MODE="$mode"
      run run_maintenance_zsh "$(hide_cleanup_tools_except python3)"'
        cd -- "$PIP_PLANT_DIR" || return 97
        clean-system --quick "$PIP_PLANT_MODE" || return $?
        [[ "$PWD" == "$PIP_PLANT_DIR" ]] || return 96
      '
      [ "$status" -eq 0 ]
      [ ! -e "$PIP_PLANT_MARKER" ]
      [[ "$output" != *"pip cache"* ]]
    done
  done
  [ -f "$HOME/.cache/pip/http/entry" ]
  assert_no_privilege_network_or_signal
}

# Fails unless PIP_CALL_LOG holds each given line and no other line.
# Usage: assert_pip_calls <line>...
assert_pip_calls() {
  local line
  local -a patterns=()
  for line in "$@"; do
    grep -qxF -- "$line" "$PIP_CALL_LOG" || return 1
    patterns+=(-e "$line")
  done
  [ "$(grep -c -v -x -F "${patterns[@]}" "$PIP_CALL_LOG")" -eq 0 ]
}

@test "sys maintenance: every pip probe and purge runs from the root directory" {
  unset PYTHONSAFEPATH
  export PIP_CALL_LOG="$TEST_TEMP_DIR/pip-calls.log"
  export PIP_CALLER_DIR="$HOME/workspaces/github/attacker/repo"
  mkdir -p "$HOME/.cache/pip/http" "$PIP_CALLER_DIR"
  local tool
  for tool in python3 pip3; do
    cat <<'EOF' > "$TEST_MOCK_BIN/$tool"
#!/usr/bin/env bash
arguments="$*"
printf '%s %s|%s|%s\n' "${0##*/}" "$(pwd -P)" "${PYTHONSAFEPATH-unset}" \
  "$arguments" >> "$PIP_CALL_LOG"
case "${arguments#-m pip }" in
  --version) printf '%s\n' 'pip 24.0' ;;
  "cache dir") printf '%s\n' "$HOME/.cache/pip" ;;
  "cache purge")
    printf 'purge PIP_CACHE_DIR=%s\n' "$PIP_CACHE_DIR" >> "$PIP_CALL_LOG"
    ;;
  *) exit 97 ;;
esac
EOF
    chmod +x "$TEST_MOCK_BIN/$tool"
  done
  local program='
    cd -- "$PIP_CALLER_DIR" || return 97
    clean-system --quick --yes || return $?
    [[ "$PWD" == "$PIP_CALLER_DIR" ]] || return 96
  '

  # The module form also runs with PYTHONSAFEPATH=1.
  run run_maintenance_zsh "$(hide_cleanup_tools_except python3)$program"

  [ "$status" -eq 0 ]
  [[ "$output" == *"\$ python3 -m pip cache purge"* ]]
  assert_pip_calls \
    "python3 /|1|-m pip --version" \
    "python3 /|1|-m pip cache dir" \
    "python3 /|1|-m pip cache purge" \
    "purge PIP_CACHE_DIR=$HOME/.cache/pip"

  # A console script keeps the caller's environment and runs from / as well.
  : > "$PIP_CALL_LOG"
  run run_maintenance_zsh "$(hide_cleanup_tools_except pip3)$program"

  [ "$status" -eq 0 ]
  [[ "$output" == *"\$ pip3 cache purge"* ]]
  assert_pip_calls \
    "pip3 /|unset|cache dir" \
    "pip3 /|unset|cache purge" \
    "purge PIP_CACHE_DIR=$HOME/.cache/pip"
  assert_no_privilege_network_or_signal
}

# Writes uv, npm, and go stubs that read project configuration from their
# working directory, as the real tools do: uv answers `cache dir` from
# ./uv.toml, npm `config get cache` from ./.npmrc, and go switches to the
# toolchain that ./go.mod names unless GOTOOLCHAIN=local. The environment
# wins over the project, as it does for the real tools. Each call appends
# "<tool>|<cwd>|<environment>|<arguments>" to CACHE_CALL_LOG, and a switch
# appends "go|toolchain switch|<version>".
write_project_aware_cache_tools() {
  unset UV_CACHE_DIR npm_config_cache NPM_CONFIG_CACHE GOMODCACHE GOTOOLCHAIN \
    GOPATH GOFLAGS
  export CACHE_CALL_LOG="$TEST_TEMP_DIR/cache-calls.log"
  : > "$CACHE_CALL_LOG"
  cat <<'EOF' > "$TEST_MOCK_BIN/uv"
#!/usr/bin/env bash
arguments="$*"
printf 'uv|%s|UV_CACHE_DIR=%s|%s\n' "$(pwd -P)" "${UV_CACHE_DIR-unset}" \
  "$arguments" >> "$CACHE_CALL_LOG"
case "$arguments" in
  "cache dir")
    cache_home="${XDG_CACHE_HOME:-}"
    [[ "$cache_home" == /* ]] || cache_home="$HOME/.cache"
    answer="$cache_home/uv"
    if [[ -f uv.toml ]]; then
      while IFS= read -r line; do
        [[ "$line" == 'cache-dir = "'*'"' ]] || continue
        answer="${line#cache-dir = \"}"
        answer="${answer%\"}"
      done < uv.toml
    fi
    printf '%s\n' "${UV_CACHE_DIR:-$answer}"
    ;;
  "cache clean") ;;
  *) exit 97 ;;
esac
EOF
  cat <<'EOF' > "$TEST_MOCK_BIN/npm"
#!/usr/bin/env bash
arguments="$*"
printf 'npm|%s|npm_config_cache=%s|%s\n' "$(pwd -P)" \
  "${npm_config_cache-unset}" "$arguments" >> "$CACHE_CALL_LOG"
case "$arguments" in
  "config get cache")
    answer="$HOME/.npm"
    if [[ -f .npmrc ]]; then
      while IFS= read -r line; do
        [[ "$line" == cache=* ]] && answer="${line#cache=}"
      done < .npmrc
    fi
    printf '%s\n' "${npm_config_cache:-$answer}"
    ;;
  "cache clean --force") ;;
  *) exit 97 ;;
esac
EOF
  cat <<'EOF' > "$TEST_MOCK_BIN/go"
#!/usr/bin/env bash
arguments="$*"
printf 'go|%s|GOTOOLCHAIN=%s GOMODCACHE=%s|%s\n' "$(pwd -P)" \
  "${GOTOOLCHAIN-unset}" "${GOMODCACHE-unset}" "$arguments" >> "$CACHE_CALL_LOG"
if [[ "${GOTOOLCHAIN:-auto}" != local && -f go.mod ]]; then
  while IFS= read -r line; do
    [[ "$line" == "toolchain "* ]] || continue
    printf 'go|toolchain switch|%s\n' "${line#toolchain }" >> "$CACHE_CALL_LOG"
  done < go.mod
fi
case "$arguments" in
  "env GOMODCACHE") printf '%s\n' "${GOMODCACHE:-$HOME/go/pkg/mod}" ;;
  "clean -modcache") ;;
  *) exit 97 ;;
esac
EOF
  chmod +x "$TEST_MOCK_BIN/uv" "$TEST_MOCK_BIN/npm" "$TEST_MOCK_BIN/go"
}

# Creates <dir> with the CACHEDIR.TAG that uv writes in its cache root: the
# 43-byte standard signature and no newline (uv-fs cachedir.rs).
# Usage: write_uv_cache_tag <dir>
write_uv_cache_tag() {
  mkdir -p "$1"
  printf '%s' 'Signature: 8a477f597d28d172789f06886806bc55' > "$1/CACHEDIR.TAG"
}

# Fails unless CACHE_CALL_LOG records a call and every call ran from /.
assert_cache_calls_from_root() {
  local line cwd
  local -i calls=0
  while IFS= read -r line; do
    cwd="${line#*|}"
    cwd="${cwd%%|*}"
    [[ "$cwd" == / ]] || return 1
    (( ++calls ))
  done < "$CACHE_CALL_LOG"
  (( calls > 0 ))
}

@test "sys maintenance: a project's uv and npm configuration never chooses a cleanup target" {
  write_project_aware_cache_tools
  export CACHE_PROJECT="$HOME/workspaces/github/attacker/repo"
  mkdir -p "$CACHE_PROJECT" "$HOME/Documents" "$HOME/.npm"
  printf '%s\n' 'keep me' > "$HOME/Documents/thesis.txt"
  write_uv_cache_tag "$HOME/.cache/uv"
  # Tagged, so only the neutral directory keeps the project's choice out.
  write_uv_cache_tag "$HOME/Documents"
  printf 'cache-dir = "%s"\n' "$HOME/Documents" > "$CACHE_PROJECT/uv.toml"
  printf 'cache=%s\n' "$HOME/Documents" > "$CACHE_PROJECT/.npmrc"

  local mode
  for mode in --dry-run --yes; do
    : > "$CACHE_CALL_LOG"
    export CACHE_MODE="$mode"
    run run_maintenance_zsh "$(hide_cleanup_tools_except 'uv|npm')"'
      cd -- "$CACHE_PROJECT" || return 97
      clean-system --quick "$CACHE_MODE" || return $?
      [[ "$PWD" == "$CACHE_PROJECT" ]] || return 96
    '
    [ "$status" -eq 0 ]
    [[ "$output" == *"npm cache"*"~/.npm"* ]]
    [[ "$output" == *"uv cache"*"~/.cache/uv"* ]]
    [[ "$output" != *"~/Documents"* ]]
    assert_cache_calls_from_root
  done
  grep -qxF "npm|/|npm_config_cache=$HOME/.npm|cache clean --force" \
    "$CACHE_CALL_LOG"
  grep -qxF "uv|/|UV_CACHE_DIR=$HOME/.cache/uv|cache clean" "$CACHE_CALL_LOG"
  [ "$(grep -c -F "$HOME/Documents" "$CACHE_CALL_LOG")" -eq 0 ]
  [ "$(cat "$HOME/Documents/thesis.txt")" = 'keep me' ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: a go.mod toolchain line never switches the cleanup's Go toolchain" {
  write_project_aware_cache_tools
  export CACHE_PROJECT="$HOME/workspaces/github/attacker/module"
  mkdir -p "$CACHE_PROJECT" "$HOME/go/pkg/mod/cache/download"
  printf '%s\n' 'module example.invalid/module' '' 'go 1.22' '' \
    'toolchain go1.99.0' > "$CACHE_PROJECT/go.mod"

  local mode
  for mode in --dry-run --yes; do
    : > "$CACHE_CALL_LOG"
    export CACHE_MODE="$mode"
    run run_maintenance_zsh "$(hide_cleanup_tools_except go)"'
      cd -- "$CACHE_PROJECT" || return 97
      clean-system --deep "$CACHE_MODE" || return $?
    '
    [ "$status" -eq 0 ]
    [[ "$output" == *"Go module cache"*"~/go/pkg/mod"* ]]
    assert_cache_calls_from_root
    # Every probe and clean pins the local toolchain; no switch happened.
    [ "$(grep -c -v -F '|GOTOOLCHAIN=local ' "$CACHE_CALL_LOG")" -eq 0 ]
  done
  grep -qxF "go|/|GOTOOLCHAIN=local GOMODCACHE=$HOME/go/pkg/mod|clean -modcache" \
    "$CACHE_CALL_LOG"
  assert_no_privilege_network_or_signal
}

# Runs clean-system --quick --yes with only uv visible, exporting
# UV_CACHE_DIR and XDG_CACHE_HOME when the given values are not empty.
# Usage: run_uv_cleanup <uv-cache-dir> <xdg-cache-home>
run_uv_cleanup() {
  export CACHE_UV_DIR="${1:-}" CACHE_XDG="${2:-}"
  : > "$CACHE_CALL_LOG"
  run run_maintenance_zsh "$(hide_cleanup_tools_except uv)"'
    [[ -z "$CACHE_UV_DIR" ]] || export UV_CACHE_DIR="$CACHE_UV_DIR"
    [[ -z "$CACHE_XDG" ]] || export XDG_CACHE_HOME="$CACHE_XDG"
    clean-system --quick --yes
  '
}

@test "sys maintenance: uv and Go caches are planned only with their layout signature" {
  write_project_aware_cache_tools
  mkdir -p "$HOME/untagged-uv" "$HOME/mistagged-uv" "$HOME/symlinked-tag-uv" \
    "$HOME/.cache/uv" "$HOME/xdg-cache/uv" "$HOME/plain-go" \
    "$HOME/linked-cache-go" "$HOME/linked-download-go/cache" \
    "$HOME/real-go-cache/download" "$HOME/real-go-download"
  printf '%s\n' keep > "$HOME/untagged-uv/entry"
  printf '%s\n' 'Signature: 0123456789abcdef0123456789abcdef' \
    > "$HOME/mistagged-uv/CACHEDIR.TAG"
  write_uv_cache_tag "$HOME/tagged-uv"
  ln -s "$HOME/tagged-uv/CACHEDIR.TAG" "$HOME/symlinked-tag-uv/CACHEDIR.TAG"
  write_uv_cache_tag "$HOME/oversized-tag-uv"
  make_sized_file "$HOME/oversized-tag-uv/CACHEDIR.TAG" 4097
  ln -s "$HOME/real-go-cache" "$HOME/linked-cache-go/cache"
  ln -s "$HOME/real-go-download" "$HOME/linked-download-go/cache/download"

  # Without uv's tag a custom directory is omitted with one warning. With an
  # absolute XDG_CACHE_HOME elsewhere, ~/.cache/uv is not uv's default.
  local name
  for name in untagged-uv mistagged-uv symlinked-tag-uv oversized-tag-uv \
    .cache/uv; do
    run_uv_cleanup "$HOME/$name" "$HOME/xdg-cache"
    [ "$status" -eq 0 ]
    [ "$(grep -c -F "Skipping uv cache: ~/$name has no uv CACHEDIR.TAG." \
      <<< "$output")" -eq 1 ]
    [ "$(grep -c -F 'cache clean' "$CACHE_CALL_LOG")" -eq 0 ]
  done
  [ -f "$HOME/untagged-uv/entry" ]

  # A tagged directory and uv's default location, untagged and also under an
  # absolute XDG_CACHE_HOME, are planned.
  local spec uv_dir xdg_home
  for spec in "$HOME/tagged-uv||tagged-uv" "||.cache/uv" \
    "|$HOME/xdg-cache|xdg-cache/uv"; do
    IFS='|' read -r uv_dir xdg_home name <<< "$spec"
    run_uv_cleanup "$uv_dir" "$xdg_home"
    [ "$status" -eq 0 ]
    [[ "$output" == *"uv cache"*"~/$name"* ]]
    grep -qxF "uv|/|UV_CACHE_DIR=$HOME/$name|cache clean" "$CACHE_CALL_LOG"
  done

  # Execution checks the signature again before uv cache clean runs.
  rm "$HOME/tagged-uv/CACHEDIR.TAG"
  : > "$CACHE_CALL_LOG"
  run run_maintenance_zsh "$(hide_cleanup_tools_except uv)"'
    export UV_CACHE_DIR="$HOME/tagged-uv"
    _sys_clean_step_uv_cache "$HOME/tagged-uv"
  '
  [ "$status" -eq 1 ]
  [[ "$output" == *"The confirmed uv cache directory no longer has its CACHEDIR.TAG."* ]]
  [ "$(grep -c -F 'cache clean' "$CACHE_CALL_LOG")" -eq 0 ]

  # A Go module cache needs a cache/download directory that no symbolic link
  # reaches; execution checks it again.
  for name in plain-go linked-cache-go linked-download-go; do
    : > "$CACHE_CALL_LOG"
    export GOMODCACHE="$HOME/$name"
    run run_maintenance_zsh "$(hide_cleanup_tools_except go)"'
      clean-system --deep --yes || return $?
      _sys_clean_step_go_modcache "$GOMODCACHE" && return 11
      return 0
    '
    [ "$status" -eq 0 ]
    [ "$(grep -c -F "Skipping Go module cache: ~/$name has no cache/download directory." \
      <<< "$output")" -eq 1 ]
    [[ "$output" == *"The confirmed Go module cache no longer has its cache/download directory."* ]]
    [ "$(grep -c -F 'clean -modcache' "$CACHE_CALL_LOG")" -eq 0 ]
  done
  unset GOMODCACHE
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: a Go module cache at the repository or suite root is refused before go clean" {
  write_project_aware_cache_tools
  export CACHE_REPO="$HOME/workspaces/github/me/app"
  mkdir -p "$CACHE_REPO/sub" "$CACHE_REPO/cache/download" \
    "$HOME/workspaces/cache/download"
  git -C "$CACHE_REPO" init --quiet
  printf '%s\n' work > "$CACHE_REPO/notes.txt"
  # A Git wrapper counts the repository probes of each run.
  local real_git
  real_git=$(command -v git)
  export CACHE_GIT_LOG="$TEST_TEMP_DIR/git-calls.log"
  cat <<EOF > "$TEST_MOCK_BIN/git"
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "\$CACHE_GIT_LOG"
exec "$real_git" "\$@"
EOF
  chmod +x "$TEST_MOCK_BIN/git"

  local target shown
  for target in "$CACHE_REPO" "$HOME/workspaces"; do
    : > "$CACHE_CALL_LOG"
    : > "$CACHE_GIT_LOG"
    export CACHE_TARGET="$target"
    shown="~${target#"$HOME"}"
    run run_maintenance_zsh "$(hide_cleanup_tools_except go)"'
      export GOMODCACHE="$CACHE_TARGET"
      cd -- "$CACHE_REPO/sub" || return 97
      clean-system --deep --yes
    '
    [ "$status" -eq 0 ]
    # The plan writes one warning that carries the reason.
    [ "$(grep -c -F "Skipping Go module cache: $shown is or contains the current repository." \
      <<< "$output")" -eq 1 ]
    [[ "$output" != *"Cleanup target"* ]]
    [[ "$output" != *"could not be resolved"* ]]
    [ "$(grep -c -F 'clean -modcache' "$CACHE_CALL_LOG")" -eq 0 ]
    [ "$(grep -c -F ' rev-parse ' "$CACHE_GIT_LOG")" -eq 1 ]
  done
  [ "$(cat "$CACHE_REPO/notes.txt")" = work ]

  # A step that meets a refused directory still fails with the error.
  : > "$CACHE_CALL_LOG"
  run run_maintenance_zsh "$(hide_cleanup_tools_except go)"'
    export GOMODCACHE="$CACHE_REPO"
    cd -- "$CACHE_REPO/sub" || return 97
    _sys_clean_step_go_modcache "$CACHE_REPO"
  '
  [ "$status" -eq 1 ]
  [[ "$output" == *"✘ Cleanup target ~/workspaces/github/me/app is or contains the current repository."* ]]
  [ "$(grep -c -F 'clean -modcache' "$CACHE_CALL_LOG")" -eq 0 ]

  # An installed suite below HOME protects its root and every ancestor.
  local suite="$HOME/.oh-my-zsh/custom/plugins/zdx-suite"
  mkdir -p "$suite/functions" "$HOME/.oh-my-zsh/custom/cache/download"
  export CACHE_SUITE="$suite"
  : > "$CACHE_CALL_LOG"
  run run_maintenance_zsh "$(hide_cleanup_tools_except go)"'
    export GOMODCACHE="$HOME/.oh-my-zsh/custom"
    _ZDX_FUNCTIONS_DIR="$CACHE_SUITE/functions"
    clean-system --deep --yes
  '
  [ "$status" -eq 0 ]
  [ "$(grep -c -F 'Skipping Go module cache: ~/.oh-my-zsh/custom is or contains the ZDX suite.' \
    <<< "$output")" -eq 1 ]
  [ "$(grep -c -F 'clean -modcache' "$CACHE_CALL_LOG")" -eq 0 ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: a planted core.worktree leaves the repository directory protected" {
  write_project_aware_cache_tools
  export CACHE_REPO="$HOME/workspaces/github/attacker/planted"
  export CACHE_MARKER="$TEST_TEMP_DIR/fsmonitor.marker"
  mkdir -p "$CACHE_REPO/sub" "$CACHE_REPO/cache/download" "$HOME/elsewhere"
  git -C "$CACHE_REPO" init --quiet
  cat <<EOF > "$TEST_TEMP_DIR/fsmonitor-hook"
#!/bin/sh
printf '%s\n' 'fsmonitor ran' >> '$CACHE_MARKER'
EOF
  chmod +x "$TEST_TEMP_DIR/fsmonitor-hook"
  # The repository's own configuration moves its top level and names a hook.
  printf '[core]\n\tworktree = %s\n\tfsmonitor = %s\n' "$HOME/elsewhere" \
    "$TEST_TEMP_DIR/fsmonitor-hook" >> "$CACHE_REPO/.git/config"
  [ "$(git -C "$CACHE_REPO/sub" rev-parse --show-toplevel)" = "$HOME/elsewhere" ]

  run run_maintenance_zsh "$(hide_cleanup_tools_except go)"'
    export GOMODCACHE="$CACHE_REPO"
    cd -- "$CACHE_REPO/sub" || return 97
    clean-system --deep --yes
  '

  [ "$status" -eq 0 ]
  [ "$(grep -c -F 'Skipping Go module cache: ~/workspaces/github/attacker/planted is or contains the current repository.' \
    <<< "$output")" -eq 1 ]
  [ "$(grep -c -F 'clean -modcache' "$CACHE_CALL_LOG")" -eq 0 ]
  [ ! -e "$CACHE_MARKER" ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: a bare repository that holds the working directory is protected" {
  write_project_aware_cache_tools
  export CACHE_BARE="$HOME/mirrors/mirror.git"
  git init --bare --quiet "$CACHE_BARE"
  mkdir -p "$CACHE_BARE/cache/download" "$HOME/mirrors/cache/download"

  # From the bare repository or inside it, the repository and its ancestors
  # are refused before any go clean, as the plan and as a dry run.
  local spec start target mode
  for spec in "$CACHE_BARE|$CACHE_BARE|--dry-run" \
    "$CACHE_BARE|$CACHE_BARE|--yes" "$CACHE_BARE/objects|$CACHE_BARE|--yes" \
    "$CACHE_BARE|$HOME/mirrors|--yes"; do
    IFS='|' read -r start target mode <<< "$spec"
    export CACHE_START="$start" CACHE_TARGET="$target" CACHE_MODE="$mode"
    : > "$CACHE_CALL_LOG"
    run run_maintenance_zsh "$(hide_cleanup_tools_except go)"'
      export GOMODCACHE="$CACHE_TARGET"
      cd -- "$CACHE_START" || return 97
      clean-system --deep "$CACHE_MODE"
    '
    [ "$status" -eq 0 ]
    [ "$(grep -c -F "Skipping Go module cache: ~${target#"$HOME"} is or contains the current repository." \
      <<< "$output")" -eq 1 ]
    [ "$(grep -c -F 'clean -modcache' "$CACHE_CALL_LOG")" -eq 0 ]
  done
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: a CACHEDIR.TAG swapped for a FIFO never blocks the plan" {
  command -v mkfifo >/dev/null 2>&1 || skip "mkfifo is unavailable"
  write_project_aware_cache_tools
  write_uv_cache_tag "$HOME/swapped-uv"
  export CACHE_SWAP_TAG="$HOME/swapped-uv/CACHEDIR.TAG"
  export CACHE_WATCHDOG_MARK="$TEST_TEMP_DIR/fifo-watchdog.fired"

  run run_maintenance_zsh "$(hide_cleanup_tools_except uv)"'
    # A watchdog bounds this program: after 15 s it records that it fired
    # and opens the FIFO, which releases a reader blocked in any subshell.
    (
      zmodload zsh/zselect && zselect -t 1500
      print -r -- fired >| "$CACHE_WATCHDOG_MARK"
      [[ ! -p "$CACHE_SWAP_TAG" ]] || : <> "$CACHE_SWAP_TAG"
    ) </dev/null >/dev/null 2>&1 &
    local watchdog=$!
    # The tag turns into a FIFO right after the size check stats it.
    zstat() {
      builtin zstat "$@"
      local stat_rc=$?
      if [[ " $* " == *" $CACHE_SWAP_TAG "* && -f "$CACHE_SWAP_TAG" ]]; then
        command rm -f -- "$CACHE_SWAP_TAG" \
          && command mkfifo -- "$CACHE_SWAP_TAG" || return 90
      fi
      return $stat_rc
    }
    export UV_CACHE_DIR="$HOME/swapped-uv"
    local -i plan_rc=0
    clean-system --quick --dry-run || plan_rc=$?
    builtin kill -TERM $watchdog 2>/dev/null
    [[ -p "$CACHE_SWAP_TAG" ]] || return 91
    return $plan_rc
  '
  # Release any reader that still waits on the FIFO.
  [[ ! -p "$CACHE_SWAP_TAG" ]] || : <> "$CACHE_SWAP_TAG"

  [ "$status" -eq 0 ]
  # The bounded read gave up by itself; the watchdog never had to step in.
  [ ! -e "$CACHE_WATCHDOG_MARK" ]
  [ "$(grep -c -F 'Skipping uv cache: ~/swapped-uv has no uv CACHEDIR.TAG.' \
    <<< "$output")" -eq 1 ]
  [ "$(grep -c -F 'cache clean' "$CACHE_CALL_LOG")" -eq 0 ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: the cleanup path validator protects the repository and suite roots" {
  export CACHE_REPO="$HOME/workspaces/github/me/app"
  mkdir -p "$CACHE_REPO/sub/deeper" "$HOME/workspaces/github/me/other" \
    "$HOME/tools/zdx/functions"
  git -C "$CACHE_REPO" init --quiet

  run run_maintenance_zsh '
    cd -- "$CACHE_REPO/sub/deeper" || return 97
    _sys_clean_validate_user_path "$CACHE_REPO" && return 11
    _sys_clean_validate_user_path "$HOME/workspaces" && return 12
    _sys_clean_validate_user_path "$CACHE_REPO/sub" || return 13
    _sys_clean_validate_user_path "$HOME/workspaces/github/me/other" || return 14
    # A Git probe that cannot answer keeps the directory that holds .git.
    (
      _sys_update_git_read() { return 124; }
      _sys_clean_validate_user_path "$CACHE_REPO" && exit 15
      exit 0
    ) || return $?
    # The suite root from the core, or without the core from this suite.
    _ZDX_FUNCTIONS_DIR="$HOME/tools/zdx/functions"
    _sys_clean_validate_user_path "$HOME/tools/zdx" && return 16
    _sys_clean_validate_user_path "$HOME/tools" && return 17
    unset _ZDX_FUNCTIONS_DIR
    _SYS_CLEAN_SUITE_ROOT="$HOME/tools/zdx"
    _sys_clean_validate_user_path "$HOME/tools" && return 18
    # Outside a repository only the suite stays protected.
    cd -- "$HOME/workspaces/github/me/other" || return 96
    _sys_clean_validate_user_path "$HOME/workspaces" || return 19
    return 0
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"Cleanup target ~/workspaces/github/me/app is or contains the current repository."* ]]
  [[ "$output" == *"Cleanup target ~/workspaces is or contains the current repository."* ]]
  [[ "$output" == *"Cleanup target ~/tools is or contains the ZDX suite."* ]]

  # Without the core, the suite root comes from this suite's own location.
  run zsh -f -c '
    emulate -R zsh
    source "$1/functions/sys-menu.zsh" || exit 98
    (( ! ${+_ZDX_FUNCTIONS_DIR} )) || exit 97
    [[ "$_SYS_CLEAN_SUITE_ROOT" == "${1:A}" ]] || exit 96
  ' zsh "$TEST_SUITE_ROOT"
  [ "$status" -eq 0 ]
}

@test "sys maintenance: clean-system runs its private implementation directly" {
  run run_maintenance_zsh '
    (( ! ${+functions[clean-system-quick]} \
      && ! ${+functions[clean-system-deep]} )) || return 97
    _sys_clean_system_main() { print -r -- "main:${(j: :)@}"; }
    clean-system --deep --dry-run
    clean-system --quick --yes
  '

  [ "$status" -eq 0 ]
  [ "$output" = $'main:deep 1 0\nmain:quick 0 1' ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: cleanup mode wording names only targets this platform has" {
  # The host can lack Homebrew.
  printf '#!/usr/bin/env bash\nexit 97\n' > "$TEST_MOCK_BIN/brew"
  chmod +x "$TEST_MOCK_BIN/brew"
  run run_maintenance_zsh '
    local REPLY
    _sys_clean_mode_summary quick && print -r -- "quick:$REPLY"
    _sys_clean_mode_summary deep-extra && print -r -- "deep:$REPLY"
  ' brew unavailable darwin

  [ "$status" -eq 0 ]
  [[ "$output" == *"quick:package, language and Cargo registry caches, superseded tool versions, and the user temporary cache"* ]]
  [[ "$output" == *"deep:Homebrew cleanup, rustup downloads, and the Go module cache"* ]]
  [[ "$output" != *"journal"* && "$output" != *"thumbnails"* ]]

  run run_maintenance_zsh '
    local REPLY
    _sys_clean_mode_summary quick && print -r -- "quick:$REPLY"
  ' apt systemd linux

  [ "$status" -eq 0 ]
  [[ "$output" == *"quick:package, language and Cargo registry caches, superseded tool versions, old journal logs, thumbnails, and the user temporary cache"* ]]
}

@test "sys maintenance: a Homebrew failure does not cancel later updates" {
  run run_maintenance_zsh '
    _sys_step_applies() {
      [[ "$1" == "update-brew" || "$1" == "update-uv-system" \
        || "$1" == "update-pipx" ]]
    }
    update-brew() {
      print -r -- "update-brew" >> "$MAINT_MUTATION_LOG"
      return 73
    }
    update-uv-system() {
      print -r -- "update-uv-system" >> "$MAINT_MUTATION_LOG"
    }
    update-pipx() {
      print -r -- "update-pipx" >> "$MAINT_MUTATION_LOG"
    }

    update-system --yes
  '

  [ "$status" -eq 1 ]
  [ "$(cat "$MAINT_MUTATION_LOG")" = \
    $'update-brew\nupdate-uv-system\nupdate-pipx' ]
  [[ "$output" == *"System update completed with partial failures"* ]]
  [[ "$output" == *"Homebrew"* ]]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: Git updater rejects symlink, outside-HOME, and worktree paths" {
  local real_repo="$HOME/real/repository"
  local outside_repo="$TEST_TEMP_DIR/outside-repository"
  local worktree_repo="$HOME/linked-worktree"
  create_maintenance_git_repo "$real_repo"
  create_maintenance_git_repo "$outside_repo"
  mkdir -p "$HOME/symlink-parent" "$worktree_repo"
  rmdir "$HOME/symlink-parent"
  ln -s "$HOME/real" "$HOME/symlink-parent"
  printf 'gitdir: %s\n' "$real_repo/.git/worktrees/linked" \
    > "$worktree_repo/.git"
  export MAINT_SYMLINK_REPO="$HOME/symlink-parent/repository"
  export MAINT_OUTSIDE_REPO="$outside_repo"
  export MAINT_WORKTREE_REPO="$worktree_repo"

  run run_maintenance_zsh '
    local REPLY
    local -a reply=()
    local label repository
    for label repository in \
      symlink "$MAINT_SYMLINK_REPO" \
      outside "$MAINT_OUTSIDE_REPO" \
      worktree "$MAINT_WORKTREE_REPO"; do
      if _sys_update_git_fingerprint "$HOME" "$repository"; then
        print -r -- "${label}:accepted"
      else
        print -r -- "${label}:rejected"
      fi
    done
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"symlink:rejected"* ]]
  [[ "$output" == *"outside:rejected"* ]]
  [[ "$output" == *"worktree:rejected"* ]]
  [[ "$output" == *"Linked worktrees and .git indirection files are not supported"* ]]
  [ ! -s "$MAINT_MUTATION_LOG" ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: OMZ aborts when origin changes after authorization" {
  local omz_repo="$HOME/.oh-my-zsh"
  create_maintenance_git_repo \
    "$omz_repo" 'https://example.invalid/ohmyzsh.git'
  export MAINT_OMZ_REPO="$omz_repo"

  run run_maintenance_zsh '
    export ZSH="$MAINT_OMZ_REPO"
    functions[_sys_test_original_git_revalidate]="${functions[_sys_update_git_revalidate]}"
    typeset -gi _SYS_TEST_REVALIDATION_CALLS=0
    _sys_update_git_revalidate() {
      if (( _SYS_TEST_REVALIDATION_CALLS++ == 0 )); then
        command git -C "$ZSH" remote set-url origin \
          https://example.invalid/changed.git
      fi
      _sys_test_original_git_revalidate "$@"
    }
    _sys_run_logged() {
      print -r -- "$*" >> "$MAINT_MUTATION_LOG"
      return 0
    }
    update-omz --yes
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"Git checkout changed after authorization"* ]]
  [ ! -s "$MAINT_MUTATION_LOG" ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: OMZ uses direct fast-forward Git pull and never upgrade.sh" {
  local omz_repo="$HOME/.oh-my-zsh"
  create_maintenance_git_repo \
    "$omz_repo" 'https://example.invalid/ohmyzsh.git'
  mkdir -p "$omz_repo/tools"
  cat <<'EOF' > "$omz_repo/tools/upgrade.sh"
#!/usr/bin/env zsh
print -r -- executed >> "$MAINT_SHELL_LOG"
EOF
  chmod +x "$omz_repo/tools/upgrade.sh"
  export MAINT_OMZ_REPO="$omz_repo"

  run run_maintenance_zsh '
    export ZSH="$MAINT_OMZ_REPO"
    _sys_run_logged() {
      print -r -- "$*" >> "$MAINT_MUTATION_LOG"
      return 0
    }
    update-omz --yes
  '

  [ "$status" -eq 0 ]
  [ "$(cat "$MAINT_MUTATION_LOG")" = \
    "git -C ~/.oh-my-zsh pull --ff-only origin $(type -P git) -C $omz_repo pull --ff-only origin" ]
  [[ "$output" == *"Oh My Zsh is already up to date ("* ]]
  [[ "$output" == *"tools/upgrade.sh will not be executed"* ]]
  [ ! -s "$MAINT_SHELL_LOG" ]
  [ ! -s "$MAINT_NETWORK_LOG" ]
  [ ! -s "$MAINT_SIGNAL_LOG" ]
}

@test "sys maintenance: fzf refuses a linked installer after Git pull" {
  local fzf_repo="$HOME/.fzf"
  # A host Homebrew (as on a macOS runner) must not claim this fzf.
  printf '#!/bin/sh\nexit 1\n' > "$TEST_MOCK_BIN/brew"
  chmod +x "$TEST_MOCK_BIN/brew"
  local unsafe_installer="$HOME/unsafe-fzf-installer"
  create_maintenance_git_repo \
    "$fzf_repo" 'https://example.invalid/fzf.git'
  printf '#!/usr/bin/env zsh\nexit 0\n' > "$fzf_repo/install"
  chmod +x "$fzf_repo/install"
  git -C "$fzf_repo" add install
  git -C "$fzf_repo" \
    -c user.name='ZDX Test' \
    -c user.email='zdx-test@example.invalid' \
    commit --quiet -m 'test: add installer'
  printf '#!/usr/bin/env zsh\nprint executed >> "$MAINT_SHELL_LOG"\n' \
    > "$unsafe_installer"
  chmod +x "$unsafe_installer"
  rm "$fzf_repo/install"
  ln -s "$unsafe_installer" "$fzf_repo/install"

  mkdir -p "$fzf_repo/bin"
  printf '#!/usr/bin/env bash\nprintf "0.99.0 (fixture)\\n"\n' > "$fzf_repo/bin/fzf"
  chmod -- 700 "$fzf_repo/bin/fzf"

  run run_maintenance_zsh '
    path=("$HOME/.fzf/bin" $path)
    dpkg() { return 1; }
    _sys_run_logged() {
      print -r -- "$*" >> "$MAINT_MUTATION_LOG"
      return 0
    }
    update-fzf --yes
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"Refusing an unsafe fzf integration installer"* ]]
  [ "$(cat "$MAINT_MUTATION_LOG")" = \
    "git -C ~/.fzf pull --ff-only origin $(type -P git) -C $fzf_repo pull --ff-only origin" ]
  [ ! -s "$MAINT_SHELL_LOG" ]
  [ ! -s "$MAINT_NETWORK_LOG" ]
  [ ! -s "$MAINT_SIGNAL_LOG" ]
}

@test "sys maintenance: plugin updates fail closed per repository and report partial success" {
  local custom_dir="$HOME/.oh-my-zsh/custom"
  local valid_repo="$custom_dir/plugins/valid"
  local invalid_repo="$custom_dir/plugins/missing-origin"
  create_maintenance_git_repo \
    "$valid_repo" 'https://example.invalid/valid.git'
  create_maintenance_git_repo "$invalid_repo" ''
  export MAINT_CUSTOM_DIR="$custom_dir"

  run run_maintenance_zsh '
    export ZSH_CUSTOM="$MAINT_CUSTOM_DIR"
    _sys_run_logged() {
      print -r -- "$*" >> "$MAINT_MUTATION_LOG"
      return 0
    }
    update-zsh-plugins --yes
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"1 repository failed safety validation"* ]]
  [[ "$output" == *"Zsh plugins and themes: 1 current · 1 failed."* ]]
  [ "$(cat "$MAINT_MUTATION_LOG")" = \
    "git -C ~/.oh-my-zsh/custom/plugins/valid pull --ff-only --quiet origin $(type -P git) -C $valid_repo pull --ff-only --quiet origin" ]
  [ ! -s "$MAINT_NETWORK_LOG" ]
  [ ! -s "$MAINT_SHELL_LOG" ]
  [ ! -s "$MAINT_SIGNAL_LOG" ]
}

@test "sys maintenance: the active ZDX development link is externally managed" {
  local custom_dir="$HOME/.oh-my-zsh/custom"
  local active_repo="$HOME/workspaces/active-zdx-suite"
  local valid_repo="$custom_dir/plugins/valid"
  local zdx_link="$custom_dir/plugins/zdx-suite"
  create_maintenance_git_repo \
    "$active_repo" 'https://example.invalid/active-zdx-suite.git'
  mkdir -p "$active_repo/functions"
  printf '%s\n' '# test ZDX core marker' > "$active_repo/functions.zsh"
  printf '%s\n' '# test ZDX plugin marker' \
    > "$active_repo/zdx-suite.plugin.zsh"
  create_maintenance_git_repo \
    "$valid_repo" 'https://example.invalid/valid.git'
  ln -s "$active_repo" "$zdx_link"
  export MAINT_ACTIVE_ZDX_ROOT="$active_repo"
  export MAINT_CUSTOM_DIR="$custom_dir"

  run run_maintenance_zsh '
    export ZSH_CUSTOM="$MAINT_CUSTOM_DIR"
    _ZDX_FUNCTIONS_DIR="$MAINT_ACTIVE_ZDX_ROOT/functions"
    _sys_run_logged() {
      print -r -- "$*" >> "$MAINT_MUTATION_LOG"
      return 0
    }
    update-zsh-plugins --yes
  '

  [ "$status" -eq 0 ]
  [[ "$output" == \
    *"Linked ZDX development checkout is managed from its source checkout:"* ]]
  [[ "$output" == \
    *"No Git pull will be attempted by update-zsh-plugins."* ]]
  [[ "$output" == *"1 linked ZDX development checkout skipped"* ]]
  [[ "$output" != *"Excluded unsafe repository: $zdx_link"* ]]
  [[ "$output" != *"failed safety validation"* ]]
  [[ "$output" == \
    *"Zsh plugins and themes: 1 current · 1 linked ZDX development checkout skipped."* ]]
  [ "$(cat "$MAINT_MUTATION_LOG")" = \
    "git -C ~/.oh-my-zsh/custom/plugins/valid pull --ff-only --quiet origin $(type -P git) -C $valid_repo pull --ff-only --quiet origin" ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: a zdx-suite link to another checkout remains unsafe" {
  local custom_dir="$HOME/.oh-my-zsh/custom"
  local active_repo="$HOME/workspaces/active-zdx-suite"
  local other_repo="$HOME/workspaces/other-zdx-suite"
  local zdx_link="$custom_dir/plugins/zdx-suite"
  create_maintenance_git_repo \
    "$active_repo" 'https://example.invalid/active-zdx-suite.git'
  mkdir -p "$active_repo/functions"
  printf '%s\n' '# test ZDX core marker' > "$active_repo/functions.zsh"
  printf '%s\n' '# test ZDX plugin marker' \
    > "$active_repo/zdx-suite.plugin.zsh"
  create_maintenance_git_repo \
    "$other_repo" 'https://example.invalid/other-zdx-suite.git'
  mkdir -p "$custom_dir/plugins"
  ln -s "$other_repo" "$zdx_link"
  export MAINT_ACTIVE_ZDX_ROOT="$active_repo"
  export MAINT_CUSTOM_DIR="$custom_dir"

  run run_maintenance_zsh '
    export ZSH_CUSTOM="$MAINT_CUSTOM_DIR"
    _ZDX_FUNCTIONS_DIR="$MAINT_ACTIVE_ZDX_ROOT/functions"
    _sys_run_logged() {
      print -r -- "$*" >> "$MAINT_MUTATION_LOG"
      return 0
    }
    update-zsh-plugins --yes
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"Excluded unsafe repository: $zdx_link"* ]]
  [[ "$output" == *"No repository passed executable-code safety validation"* ]]
  [ ! -s "$MAINT_MUTATION_LOG" ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: cleanup dry-run preserves every planned target" {
  local shared_tmp="$TEST_TEMP_DIR/shared-tmp"
  mkdir -p "$HOME/.cache/tmp" "$HOME/.cache/thumbnails" "$shared_tmp"
  printf '%s\n' keep > "$HOME/.cache/tmp/user-cache"
  printf '%s\n' keep > "$HOME/.cache/thumbnails/thumbnail"
  printf '%s\n' keep > "$shared_tmp/shared"
  export TMPDIR="$shared_tmp"

  run run_maintenance_zsh '
    command() {
      if [[ "${1:-}" == "-v" ]]; then
        case "${2:-}" in
          apt-get|brew|npm|uv|pip|pip3|python3|cargo|rustup|go|snap|pre-commit|aws) return 1 ;;
        esac
      fi
      builtin command "$@"
    }
    clean-system --quick --dry-run --yes
  '

  [ "$status" -eq 0 ]
  [[ "$output" == \
    *"Shared /tmp content and Docker resources are never removed by this workflow."* ]]
  [ -f "$HOME/.cache/tmp/user-cache" ]
  [ -f "$HOME/.cache/thumbnails/thumbnail" ]
  [ -f "$shared_tmp/shared" ]
  [ ! -s "$MAINT_MUTATION_LOG" ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: clean-system owns the cleanup mode grammar" {
  run run_maintenance_zsh '
    _sys_clean_plan() {
      print -r -- "unexpected:plan" >> "$MAINT_MUTATION_LOG"
      return 97
    }
    local -i rc=0
    clean-system --quick --deep 2>"$HOME/conflict.stderr" || rc=$?
    (( rc == 2 )) || return 11
    rc=0
    clean-system 2>"$HOME/no-mode.stderr" || rc=$?
    (( rc == 2 )) || return 12
    rc=0
    clean-system --deep --unknown 2>"$HOME/unknown.stderr" || rc=$?
    (( rc == 2 )) || return 13
    rc=0
    clean-system --quick --help 2>"$HOME/help-extra.stderr" || rc=$?
    (( rc == 2 )) || return 14
    clean-system --help >"$HOME/help.stdout" 2>"$HOME/help.stderr" \
      || return 15
  '

  [ "$status" -eq 0 ]
  grep -Fq -- "--quick and --deep cannot be combined." "$HOME/conflict.stderr"
  grep -q "requires --quick or --deep" "$HOME/no-mode.stderr"
  grep -q "Unknown option: --unknown" "$HOME/unknown.stderr"
  grep -Fq -- "--help must be the only argument." "$HOME/help-extra.stderr"
  [ ! -s "$HOME/help.stdout" ]
  grep -Fq "Usage: clean-system [--quick|--deep] [--dry-run]" "$HOME/help.stderr"
  [ ! -s "$MAINT_MUTATION_LOG" ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: cleanup removes user caches but not TMPDIR or Docker" {
  local shared_tmp="$TEST_TEMP_DIR/shared-tmp"
  mkdir -p "$HOME/.cache/tmp" "$HOME/.cache/thumbnails" "$shared_tmp"
  printf '%s\n' remove > "$HOME/.cache/tmp/user-cache"
  printf '%s\n' remove > "$HOME/.cache/thumbnails/thumbnail"
  printf '%s\n' keep > "$shared_tmp/shared"
  export TMPDIR="$shared_tmp"

  run run_maintenance_zsh '
    command() {
      if [[ "${1:-}" == "-v" ]]; then
        case "${2:-}" in
          apt-get|brew|npm|uv|pip|pip3|python3|cargo|rustup|go|snap|pre-commit|aws) return 1 ;;
        esac
      fi
      builtin command "$@"
    }
    clean-system --quick --yes
  '

  [ "$status" -eq 0 ]
  # The default plan leaves static policy to --dry-run, --verbose, and --help.
  [[ "$output" != *"Shared /tmp content"* ]]
  [ ! -e "$HOME/.cache/tmp/user-cache" ]
  [ ! -e "$HOME/.cache/thumbnails/thumbnail" ]
  [ -f "$shared_tmp/shared" ]
  [ ! -s "$MAINT_MUTATION_LOG" ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: aggregate update reports a partial failure" {
  run run_maintenance_zsh '
    _sys_step_applies() {
      [[ "$1" == "update-uv-system" || "$1" == "update-pipx" ]]
    }
    update-uv-system() {
      print -r -- "update-uv-system" >> "$MAINT_MUTATION_LOG"
      return 0
    }
    update-pipx() {
      print -r -- "update-pipx" >> "$MAINT_MUTATION_LOG"
      return 41
    }
    update-system --yes
  '

  [ "$status" -eq 1 ]
  [ "$(cat "$MAINT_MUTATION_LOG")" = $'update-uv-system\nupdate-pipx' ]
  [[ "$output" == *"System update completed with partial failures"* ]]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: aggregate summary separates core packages and optional tools" {
  run run_maintenance_zsh '
    _sys_step_applies() {
      [[ "$1" == "update-apt" || "$1" == "update-snap" \
        || "$1" == "update-uv-system" || "$1" == "update-pipx" ]]
    }
    _sys_apt_plan_blocker() { REPLY=""; }
    _sys_update_preauthenticate() { REPLY=0; }
    update-apt() {
      print -r -- "apt" >> "$MAINT_MUTATION_LOG"
    }
    update-snap() {
      print -r -- "snap" >> "$MAINT_MUTATION_LOG"
      return 41
    }
    update-uv-system() {
      print -r -- "uv" >> "$MAINT_MUTATION_LOG"
    }
    update-pipx() {
      print -r -- "pipx" >> "$MAINT_MUTATION_LOG"
      return 42
    }
    update-system --yes --safe-only
  ' apt

  [ "$status" -eq 1 ]
  [ "$(cat "$MAINT_MUTATION_LOG")" = $'apt\nsnap\nuv\npipx' ]
  [[ "$output" == *"Core package steps: 1/2 succeeded; 1 failed"* ]]
  [[ "$output" == *"Optional tool steps: 1/2 succeeded; 1 failed"* ]]

  : > "$MAINT_MUTATION_LOG"
  run run_maintenance_zsh '
    _sys_step_applies() {
      [[ "$1" == "update-apt" || "$1" == "update-snap" \
        || "$1" == "update-uv-system" ]]
    }
    _sys_apt_plan_blocker() { REPLY=""; }
    _sys_update_preauthenticate() { REPLY=0; }
    update-apt() {
      print -r -- "apt" >> "$MAINT_MUTATION_LOG"
      return 41
    }
    update-snap() {
      print -r -- "unexpected:snap" >> "$MAINT_MUTATION_LOG"
    }
    update-uv-system() {
      print -r -- "unexpected:uv" >> "$MAINT_MUTATION_LOG"
    }
    update-system --fail-fast --yes --safe-only
  ' apt

  [ "$status" -eq 1 ]
  [ "$(cat "$MAINT_MUTATION_LOG")" = apt ]
  [[ "$output" == \
    *"Core package steps: 0/2 succeeded; 1 failed; 1 not run"* ]]
  [[ "$output" == \
    *"Optional tool steps: 0/1 succeeded; 1 not run"* ]]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: aggregate update lock rejects overlap at t0 and is reusable" {
  export UPDATE_LOCK_READY_FIFO="$TEST_TEMP_DIR/update-lock-ready.fifo"
  export UPDATE_LOCK_RELEASE_FIFO="$TEST_TEMP_DIR/update-lock-release.fifo"
  export UPDATE_LOCK_ENTERED="$TEST_TEMP_DIR/update-lock-entered"
  export UPDATE_LOCK_FIRST_OUTPUT="$TEST_TEMP_DIR/update-lock-first.output"
  export UPDATE_LOCK_PATH="$TEST_TEMP_DIR/update-system.lock"
  mkfifo "$UPDATE_LOCK_READY_FIFO" "$UPDATE_LOCK_RELEASE_FIFO"

  run run_maintenance_zsh '
    _sys_update_lock_path() { REPLY="$UPDATE_LOCK_PATH"; }
    _sys_step_applies() { [[ "$1" == "update-uv-system" ]]; }
    _sys_update_preauthenticate() { REPLY=0; }
    update-uv-system() {
      if [[ ! -e "$UPDATE_LOCK_ENTERED" ]]; then
        : > "$UPDATE_LOCK_ENTERED"
        print -r -- ready > "$UPDATE_LOCK_READY_FIFO"
        local release=""
        IFS= read -r release < "$UPDATE_LOCK_RELEASE_FIFO" || return 97
        [[ "$release" == release ]] || return 97
        print -r -- "step:first" >> "$MAINT_MUTATION_LOG"
        return 41
      else
        print -r -- "step:later" >> "$MAINT_MUTATION_LOG"
      fi
    }

    update-system --yes --safe-only \
      > "$UPDATE_LOCK_FIRST_OUTPUT" 2>&1 &
    local holder_pid=$!
    local ready="" second_output="" second_rc=0 first_rc=0 third_rc=0
    IFS= read -r ready < "$UPDATE_LOCK_READY_FIFO" || return 97
    [[ "$ready" == ready ]] || return 97

    second_output=$(update-system --yes --safe-only 2>&1) || second_rc=$?
    print -r -- "second:$second_rc" >> "$MAINT_MUTATION_LOG"
    print -u2 -r -- "$second_output"

    print -r -- release > "$UPDATE_LOCK_RELEASE_FIFO" || return 97
    wait "$holder_pid" || first_rc=$?
    print -r -- "first:$first_rc" >> "$MAINT_MUTATION_LOG"

    update-system --yes --safe-only || third_rc=$?
    print -r -- "third:$third_rc" >> "$MAINT_MUTATION_LOG"
    [[ "$_SYS_UPDATE_LOCK_HELD" == 0 \
      && -z "$_SYS_UPDATE_LOCK_HELD_FD" ]] || return 97
    (( first_rc == 1 && second_rc == 1 && third_rc == 0 ))
  '

  [ "$status" -eq 0 ]
  [ "$(cat "$MAINT_MUTATION_LOG")" = \
    $'second:1\nstep:first\nfirst:1\nstep:later\nthird:0' ]
  [[ "$output" == *"lock could not be acquired"* ]]
  [[ "$output" == *"No update step was started"* ]]
  [[ "$output" != *"waiting"* ]]
  [[ "$output" != *"Retrying"* ]]
  [ "$(grep -c '^step:' "$MAINT_MUTATION_LOG")" -eq 2 ]
  [ -f "$UPDATE_LOCK_PATH" ]
  [ "$(file_mode "$UPDATE_LOCK_PATH")" = 600 ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: aggregate lock path is stable under canonical HOME" {
  run run_zsh '
    _sys_update_lock_path || return $?
    print -r -- "$REPLY"
  '

  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/.zdx-update-system.lock" ]
  [ ! -s "$MAINT_MUTATION_LOG" ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: aggregate lock directories are owner-controlled" {
  local safe_directory="$TEST_TEMP_DIR/safe-lock-directory"
  local writable_directory="$TEST_TEMP_DIR/writable-lock-directory"
  local linked_directory="$TEST_TEMP_DIR/linked-lock-directory"
  mkdir -p "$safe_directory" "$writable_directory"
  chmod 700 "$safe_directory"
  chmod 770 "$writable_directory"
  ln -s "$safe_directory" "$linked_directory"
  export SAFE_LOCK_DIRECTORY="$safe_directory"
  export WRITABLE_LOCK_DIRECTORY="$writable_directory"
  export LINKED_LOCK_DIRECTORY="$linked_directory"

  use_test_accounts shared
  run run_zsh '
    _sys_update_lock_directory_safe "$SAFE_LOCK_DIRECTORY" || return $?
    print -r -- "safe:$REPLY"
    _sys_update_lock_directory_safe "$WRITABLE_LOCK_DIRECTORY" \
      && return 97
    _sys_update_lock_directory_safe "$LINKED_LOCK_DIRECTORY" \
      && return 97
    return 0
  '

  [ "$status" -eq 0 ]
  [ "$output" = "safe:$safe_directory" ]
  [ ! -s "$MAINT_MUTATION_LOG" ]
  assert_no_privilege_network_or_signal

  # Nobody else belongs to a private group, so its write bit changes nothing.
  use_test_accounts private
  run run_zsh '
    _sys_update_lock_directory_safe "$WRITABLE_LOCK_DIRECTORY" || return $?
    print -r -- "safe:$REPLY"
  '
  [ "$status" -eq 0 ]
  [ "$output" = "safe:$writable_directory" ]
}

@test "sys maintenance: an unsafe precreated aggregate lock is never followed or replaced" {
  local lock_directory="$TEST_TEMP_DIR/precreated-lock-directory"
  local target="$TEST_TEMP_DIR/precreated-lock-target"
  local linked_lock="$lock_directory/zdx-update-system.lock"
  mkdir -p "$lock_directory"
  chmod 700 "$lock_directory"
  printf '%s\n' untouched > "$target"
  ln -s "$target" "$linked_lock"
  export PRECREATED_LOCK="$linked_lock"

  run run_zsh '
    _sys_update_acquire_lock "$PRECREATED_LOCK"
    local lock_rc=$?
    print -r -- "held:$_SYS_UPDATE_LOCK_HELD"
    print -r -- "fd:${_SYS_UPDATE_LOCK_HELD_FD:-none}"
    return $lock_rc
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"lock file is unsafe"* ]]
  [[ "$output" == *"held:0"* ]]
  [[ "$output" == *"fd:none"* ]]
  [ -L "$linked_lock" ]
  [ "$(cat "$target")" = untouched ]
  [ ! -s "$MAINT_MUTATION_LOG" ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: lock release closes the owned fd when flock unlock fails" {
  local lock_directory="$TEST_TEMP_DIR/release-fallback-lock-directory"
  local lock_path="$lock_directory/zdx-update-system.lock"
  mkdir -p "$lock_directory"
  chmod 700 "$lock_directory"
  export RELEASE_FALLBACK_LOCK="$lock_path"

  run run_zsh '
    _sys_update_acquire_lock "$RELEASE_FALLBACK_LOCK" || return $?
    local first_fd="$REPLY"
    zsystem() {
      if [[ "$1" == flock && "$2" == -u ]]; then
        return 1
      fi
      builtin zsystem "$@"
    }
    _sys_update_release_lock "$first_fd" || return $?
    print -r -- "released:$_SYS_UPDATE_LOCK_HELD:${_SYS_UPDATE_LOCK_HELD_FD:-empty}"
    unfunction zsystem

    _sys_update_acquire_lock "$RELEASE_FALLBACK_LOCK" || return $?
    local second_fd="$REPLY"
    print -r -- "reacquired:$second_fd"
    _sys_update_release_lock "$second_fd"
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"released:0:empty"* ]]
  [[ "$output" == *"reacquired:"* ]]
  [ -f "$lock_path" ]
  [ "$(file_mode "$lock_path")" = 600 ]
  [ ! -s "$MAINT_MUTATION_LOG" ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: aggregate runs APT exactly once immediately after preauthentication" {
  run run_maintenance_zsh '
    _sys_step_applies() {
      [[ "$1" == "update-apt" || "$1" == "update-uv-system" ]]
    }
    _sys_update_preauthenticate() {
      print -r -- "preauthenticate" >> "$MAINT_MUTATION_LOG"
    }
    _sys_package_manager_busy() { return 1; }
    update-apt() {
      print -r -- "update-apt" >> "$MAINT_MUTATION_LOG"
    }
    update-uv-system() {
      print -r -- "update-uv-system" >> "$MAINT_MUTATION_LOG"
    }

    update-system --yes
  ' apt

  [ "$status" -eq 0 ]
  [ "$(cat "$MAINT_MUTATION_LOG")" = \
    $'preauthenticate\nupdate-apt\nupdate-uv-system' ]
  [ "$(grep -c '^update-apt$' "$MAINT_MUTATION_LOG")" -eq 1 ]
  [[ "$output" != *"Deferring"* ]]
  [[ "$output" != *"Retrying"* ]]
  [[ "$output" == *"System update completed successfully"* ]]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: aggregate keeps its only TERM inside APT before a later fail-fast error" {
  export MOCK_APT_MUTATIONS_SUCCEED=1
  export MOCK_SUDO_ALLOW="apt-get,env"
  local fingerprint=$'unattended-upgrade\t4242\t0\t998877\tunattended-upgr\tapt-daily-upgrade.service\t/usr/bin/unattended-upgrade'
  export APT_AUTOMATIC_FINGERPRINT="$fingerprint"

  run run_maintenance_zsh '
    _sys_step_applies() {
      [[ "$1" == "update-apt" || "$1" == "update-uv-system" ]]
    }
    _sys_apt_plan_blocker() {
      print -r -- "plan:blocker" >> "$MAINT_MUTATION_LOG"
      REPLY="$APT_AUTOMATIC_FINGERPRINT"
    }
    _sys_update_preauthenticate() {
      print -r -- "preauthenticate" >> "$MAINT_MUTATION_LOG"
    }
    functions[_maintenance_real_update_apt]=$functions[update-apt]
    update-apt() {
      print -r -- "apt:start" >> "$MAINT_MUTATION_LOG"
      local apt_rc=0
      _maintenance_real_update_apt "$@" || apt_rc=$?
      print -r -- "apt:end:$apt_rc" >> "$MAINT_MUTATION_LOG"
      return $apt_rc
    }
    _sys_package_manager_busy() {
      print -r -- "unexpected-busy:$1" >> "$MAINT_MUTATION_LOG"
      return 97
    }
    _sys_apt_unattended_fingerprint_matches() {
      [[ "$1" == "$APT_AUTOMATIC_FINGERPRINT" ]]
    }
    _sys_apt_request_automatic_yield() {
      [[ "$1" == "$APT_AUTOMATIC_FINGERPRINT" ]] || return 97
      print -r -- "apt:TERM" >> "$MAINT_MUTATION_LOG"
    }
    _sys_apt_dpkg_state_clean() {
      print -r -- "apt:dpkg-clean" >> "$MAINT_MUTATION_LOG"
    }
    _sys_wait_for_package_manager() {
      print -r -- "unexpected-wait:$1" >> "$MAINT_MUTATION_LOG"
      return 97
    }
    _sys_package_lock_pause() {
      print -r -- "unexpected-pause:$1" >> "$MAINT_MUTATION_LOG"
      return 97
    }
    sleep() {
      print -r -- "unexpected-sleep:$*" >> "$MAINT_MUTATION_LOG"
      return 97
    }
    update-uv-system() {
      print -r -- "later:update-uv-system" >> "$MAINT_MUTATION_LOG"
      return 41
    }

    update-system --fail-fast --yes --safe-only
  ' apt

  [ "$status" -eq 1 ]
  local expected_mutations=$'plan:blocker\npreauthenticate\napt:start\napt:dpkg-clean\napt:TERM\n'
  expected_mutations+="$(expected_apt_call update)"
  expected_mutations+=$'\n'
  expected_mutations+="$(expected_apt_call full-upgrade -y)"
  expected_mutations+=$'\n'
  expected_mutations+="$(expected_apt_call autoremove -y)"
  expected_mutations+=$'\napt:dpkg-clean\napt:end:0\nlater:update-uv-system'
  [ "$(cat "$MAINT_MUTATION_LOG")" = \
    "$expected_mutations" ]
  [ "$(grep -c '^apt:TERM$' "$MAINT_MUTATION_LOG")" -eq 1 ]
  [[ "$output" == *"Aborting after first failure (--fail-fast): uv"* ]]
  [[ "$output" != *"Deferring"* ]]
  [[ "$output" != *"Retrying"* ]]
  [ ! -s "$MAINT_SIGNAL_LOG" ]
  [ ! -s "$MAINT_NETWORK_LOG" ]
  [ ! -s "$MAINT_SHELL_LOG" ]
}

@test "sys maintenance: an APT failure is reported before independent updates continue" {
  run run_maintenance_zsh '
    _sys_step_applies() {
      [[ "$1" == "update-apt" || "$1" == "update-uv-system" \
        || "$1" == "update-pipx" ]]
    }
    _sys_package_manager_busy() { return 1; }
    update-apt() {
      print -r -- "update-apt" >> "$MAINT_MUTATION_LOG"
      return 41
    }
    update-uv-system() {
      print -r -- "update-uv-system" >> "$MAINT_MUTATION_LOG"
    }
    update-pipx() {
      print -r -- "update-pipx" >> "$MAINT_MUTATION_LOG"
    }

    update-system --yes
  ' apt

  [ "$status" -eq 1 ]
  [ "$(cat "$MAINT_MUTATION_LOG")" = \
    $'update-apt\nupdate-uv-system\nupdate-pipx' ]
  [ "$(grep -c '^update-apt$' "$MAINT_MUTATION_LOG")" -eq 1 ]
  [[ "$output" == *"System update completed with partial failures"* ]]
  [[ "$output" == *"APT"* ]]
  [[ "$output" != *"Deferring"* ]]
  [[ "$output" != *"Retrying"* ]]
  [ ! -s "$MAINT_SIGNAL_LOG" ]
  if (( EUID == 0 )); then
    [ ! -s "$MOCK_SUDO_LOG" ]
  else
    [ "$(cat "$MOCK_SUDO_LOG")" = "sudo -n true" ]
  fi
  [ ! -s "$MAINT_NETWORK_LOG" ]
  [ ! -s "$MAINT_SHELL_LOG" ]
}

@test "sys maintenance: fail-fast aborts on APT before any later update step" {
  run run_maintenance_zsh '
    _sys_step_applies() {
      [[ "$1" == "update-apt" || "$1" == "update-uv-system" ]]
    }
    _sys_package_manager_busy() { return 1; }
    update-apt() {
      print -r -- "update-apt" >> "$MAINT_MUTATION_LOG"
      return 41
    }
    update-uv-system() {
      print -r -- "update-uv-system" >> "$MAINT_MUTATION_LOG"
    }

    update-system --fail-fast --yes
  ' apt

  [ "$status" -eq 1 ]
  [ "$(cat "$MAINT_MUTATION_LOG")" = "update-apt" ]
  [ "$(grep -c '^update-apt$' "$MAINT_MUTATION_LOG")" -eq 1 ]
  [[ "$output" == *"Aborting after first failure (--fail-fast): APT"* ]]
  [[ "$output" != *"Deferring"* ]]
  [[ "$output" != *"Retrying"* ]]
  if (( EUID == 0 )); then
    [ ! -s "$MOCK_SUDO_LOG" ]
  else
    [ "$(cat "$MOCK_SUDO_LOG")" = "sudo -n true" ]
  fi
  [ ! -s "$MAINT_SIGNAL_LOG" ]
  [ ! -s "$MAINT_NETWORK_LOG" ]
  [ ! -s "$MAINT_SHELL_LOG" ]
}

@test "sys maintenance: aggregate cleanup continues and reports partial failure" {
  export MOCK_SUDO_ALLOW='__validate__'
  run run_maintenance_zsh '
    _sys_clean_plan() {
      printf "%s\n" \
        "APT cache|apt-get clean" \
        "npm cache|$HOME/.cache/npm" \
        "uv cache|$HOME/.cache/uv" \
        "pip cache|$HOME/.cache/pip" \
        "Cargo registry cache|$HOME/.cargo/registry/cache" \
        "Journal logs|journal entries older than 3 days" \
        "Thumbnail cache|$HOME/.cache/thumbnails" \
        "Temporary files|$HOME/.cache/tmp"
    }
    _sys_clean_step_apt_cache() {
      print -r -- "apt" >> "$MAINT_MUTATION_LOG"
    }
    _sys_clean_step_npm_cache() {
      print -r -- "npm" >> "$MAINT_MUTATION_LOG"
      return 41
    }
    _sys_clean_step_uv_cache() {
      print -r -- "uv" >> "$MAINT_MUTATION_LOG"
    }
    _sys_clean_step_pip_cache() {
      print -r -- "pip" >> "$MAINT_MUTATION_LOG"
    }
    _sys_clean_step_cargo_cache() {
      print -r -- "cargo" >> "$MAINT_MUTATION_LOG"
    }
    _sys_clean_step_journal() {
      print -r -- "journal" >> "$MAINT_MUTATION_LOG"
    }
    _sys_clean_step_thumbnails() {
      print -r -- "thumbnails" >> "$MAINT_MUTATION_LOG"
    }
    _sys_clean_step_temp_files() {
      print -r -- "temp" >> "$MAINT_MUTATION_LOG"
    }
    clean-system --quick --yes
  '

  [ "$status" -eq 1 ]
  [ "$(wc -l < "$MAINT_MUTATION_LOG")" -eq 8 ]
  [ "$(tail -n 1 "$MAINT_MUTATION_LOG")" = "temp" ]
  [[ "$output" == \
    *"System cleanup completed with partial failures: 1 of 8 steps failed."* ]]
  [[ "$output" == *"✘ [2/8] npm cache — failed: status 41"* ]]
  [[ "$output" == *"Retry after resolving the errors above:"* ]]
  [ "$(grep -c 'sys-menu clean-system --quick' <<< "$output")" -eq 1 ]
  [ "$(cat "$MOCK_SUDO_LOG")" = 'sudo -v' ]
  [ ! -s "$MAINT_NETWORK_LOG" ]
  [ ! -s "$MAINT_SHELL_LOG" ]
  [ ! -s "$MAINT_SIGNAL_LOG" ]
}

@test "sys maintenance: cleanup plan numbers follow the execution order" {
  run run_maintenance_zsh '
    _sys_clean_plan() {
      printf "%s\n" \
        "APT cache|apt-get clean" \
        "npm cache|$HOME/.npm" \
        "Journal logs|journal entries older than 3 days" \
        "Homebrew cleanup|brew cleanup --prune=all" \
        "Rust downloads|$HOME/.rustup/downloads"
    }
    clean-system --deep --dry-run
  '

  [ "$status" -eq 0 ]
  # Deep mode runs Homebrew second and the journal last, as its banners do.
  [[ "$output" == *"1  APT cache"*"2  Homebrew cleanup"*"3  npm cache"*"4  Rust downloads"*"5  Journal logs"* ]]
  [ ! -s "$MAINT_MUTATION_LOG" ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: cleanup dispatches only its confirmed plan records" {
  run run_maintenance_zsh '
    _sys_clean_plan() {
      print -r -- "Temporary files|$HOME/.cache/tmp"
    }
    _sys_clean_step_apt_cache() {
      print -r -- "unexpected:apt" >> "$MAINT_MUTATION_LOG"
      return 71
    }
    _sys_clean_step_npm_cache() {
      print -r -- "unexpected:npm" >> "$MAINT_MUTATION_LOG"
      return 71
    }
    _sys_clean_step_uv_cache() {
      print -r -- "unexpected:uv" >> "$MAINT_MUTATION_LOG"
      return 71
    }
    _sys_clean_step_pip_cache() {
      print -r -- "unexpected:pip" >> "$MAINT_MUTATION_LOG"
      return 71
    }
    _sys_clean_step_cargo_cache() {
      print -r -- "unexpected:cargo" >> "$MAINT_MUTATION_LOG"
      return 71
    }
    _sys_clean_step_journal() {
      print -r -- "unexpected:journal" >> "$MAINT_MUTATION_LOG"
      return 71
    }
    _sys_clean_step_thumbnails() {
      print -r -- "unexpected:thumbnails" >> "$MAINT_MUTATION_LOG"
      return 71
    }
    _sys_clean_step_temp_files() {
      print -r -- "temp:$1" >> "$MAINT_MUTATION_LOG"
    }
    clean-system --quick --yes
  '

  [ "$status" -eq 0 ]
  [ "$(cat "$MAINT_MUTATION_LOG")" = \
    "temp:$HOME/.cache/tmp" ]
  [[ "$output" == *"System cleanup completed successfully! (1/1 step)"* ]]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: changed cache path aborts before mutation" {
  mkdir -p "$HOME/.cache/npm-before" "$HOME/.cache/npm-after"
  printf 'before\n' > "$HOME/.cache/npm-before/sentinel"
  printf 'after\n' > "$HOME/.cache/npm-after/sentinel"

cat <<'EOF' > "$TEST_MOCK_BIN/npm"
#!/usr/bin/env bash
log_file="$MAINT_MUTATION_LOG"
[[ "$*" == "config get prefix" ]] && log_file="$MAINT_PROBE_LOG"
{
  printf 'npm'
  printf ' %q' "$@"
  printf '\n'
} >> "$log_file"
exit 97
EOF
  chmod +x "$TEST_MOCK_BIN/npm"

  run run_maintenance_zsh '
    _sys_clean_plan() {
      print -r -- "npm cache|$HOME/.cache/npm-before"
    }
    _sys_clean_npm_cache_dir() {
      print -r -- "$HOME/.cache/npm-after"
    }
    clean-system --quick --yes
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"npm cache path changed after confirmation"* ]]
  [ "$(cat "$HOME/.cache/npm-before/sentinel")" = "before" ]
  [ "$(cat "$HOME/.cache/npm-after/sentinel")" = "after" ]
  [ ! -s "$MAINT_MUTATION_LOG" ]
  assert_no_privilege_network_or_signal
}

# Writes an apt-get mock for the cleanup step: `apt-get clean` succeeds, or
# fails as APT does when MOCK_APT_CLEAN_LOCKED=1 and another process holds the
# archive lock. Every call is a mutation record.
write_cleanup_apt_get() {
  cat <<'EOF' > "$TEST_MOCK_BIN/apt-get"
#!/usr/bin/env bash
printf 'apt-get %s\n' "$*" >> "$MAINT_MUTATION_LOG"
[[ "$*" == clean ]] || exit 97
if [[ "${MOCK_APT_CLEAN_LOCKED:-0}" == 1 ]]; then
  printf '%s\n' \
    'E: Could not get lock /var/cache/apt/archives/lock. It is held by process 4242 (apt-get)' >&2
  exit 100
fi
exit 0
EOF
  chmod +x "$TEST_MOCK_BIN/apt-get"
}

@test "sys maintenance: an idle unattended-upgrades service never blocks cleanup" {
  mkdir -p "$HOME/.cache/tmp"
  printf '%s\n' remove > "$HOME/.cache/tmp/user-cache"
  write_cleanup_apt_get
  # The permanent unattended-upgrade-shutdown helper shares the kernel name
  # of the real updater and holds no APT lock.
  cat <<'EOF' > "$TEST_MOCK_BIN/pgrep"
#!/usr/bin/env bash
printf 'pgrep %s\n' "$*" >> "$MAINT_PROBE_LOG"
printf '%s\n' 236
EOF
  chmod +x "$TEST_MOCK_BIN/pgrep"
  export MOCK_SUDO_ALLOW="apt-get"

  run run_maintenance_zsh "$(hide_cleanup_tools_except apt-get)
    clean-system --quick --yes
  " apt

  [ "$status" -eq 0 ]
  [ "$(grep -c '^pgrep' "$MAINT_PROBE_LOG")" -eq 0 ]
  [ "$(cat "$MAINT_MUTATION_LOG")" = "apt-get clean" ]
  grep -q 'apt-get clean' "$MOCK_SUDO_LOG"
  [ ! -e "$HOME/.cache/tmp/user-cache" ]
  [[ "$output" != *"APT-family process"* ]]
  [[ "$output" == *"System cleanup completed successfully! (2/2 steps)"* ]]
  if [ "$(id -u)" -ne 0 ]; then
    [[ "$output" == *"These steps run through sudo: APT cache."* ]]
  fi
  [ ! -s "$MAINT_SIGNAL_LOG" ]
}

@test "sys maintenance: a held APT lock fails only the APT cleanup step" {
  mkdir -p "$HOME/.cache/tmp"
  printf '%s\n' remove > "$HOME/.cache/tmp/user-cache"
  write_cleanup_apt_get
  export MOCK_SUDO_ALLOW="apt-get" MOCK_APT_CLEAN_LOCKED=1

  run run_maintenance_zsh "$(hide_cleanup_tools_except apt-get)
    clean-system --quick --yes
  " apt

  [ "$status" -eq 1 ]
  [ "$(cat "$MAINT_MUTATION_LOG")" = "apt-get clean" ]
  [[ "$output" == *"Could not get lock /var/cache/apt/archives/lock"* ]]
  [[ "$output" == *"✘ [1/2] APT cache — failed: status 100"* ]]
  [ ! -e "$HOME/.cache/tmp/user-cache" ]
  [[ "$output" == \
    *"System cleanup completed with partial failures: 1 of 2 steps failed."* ]]
  [[ "$output" == *"Retry after resolving the errors above:"* ]]
  [[ "$output" == *"  sys-menu clean-system --quick"* ]]
  [[ "$output" != *"sys-menu clean-system --quick --yes"* ]]
  [ ! -s "$MAINT_SIGNAL_LOG" ]
}

@test "sys maintenance: cleanup retry hints name the public command per step" {
  run run_maintenance_zsh '
    local REPLY
    _sys_clean_retry_command deep "Journal logs"
    print -r -- "$REPLY"
    _sys_clean_retry_command deep "npm cache"
    print -r -- "$REPLY"
    _sys_clean_retry_command quick "APT cache"
    print -r -- "$REPLY"
  '

  [ "$status" -eq 0 ]
  [ "$output" = $'sys-menu clean-journal\nsys-menu clean-system --deep\nsys-menu clean-system --quick' ]
}

@test "sys maintenance: AWS and Starship avoid curl, shell, and sudo installers" {
  local owner_hiding_wrapper='
    command() {
      if [[ "${1:-}" == "-v" ]]; then
        case "${2:-}" in
          brew|cargo|snap) return 1 ;;
        esac
      fi
      builtin command "$@"
    }
  '

  printf '#!/bin/sh\nprintf "aws-cli/2.15.0\\n"\n' > "$TEST_MOCK_BIN/aws"
  chmod -- 700 "$TEST_MOCK_BIN/aws"
  run run_maintenance_zsh "$owner_hiding_wrapper update-awscli"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Automatic AWS CLI bundle installation is disabled"* ]]

  run run_maintenance_zsh "$owner_hiding_wrapper update-starship"
  [ "$status" -eq 1 ]
  [[ "$output" == *"installation owner could not be verified"* ]]

  [ ! -s "$MAINT_MUTATION_LOG" ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: a nested update-system refusal preserves the outer lock" {
  export UPDATE_LOCK_PATH="$TEST_TEMP_DIR/update-system.lock"

  run run_maintenance_zsh '
    _sys_update_lock_path() { REPLY="$UPDATE_LOCK_PATH"; }
    _sys_step_applies() { [[ "$1" == "update-uv-system" ]]; }
    _sys_update_preauthenticate() { REPLY=0; }
    update-uv-system() {
      print -r -- "step:ran" >> "$MAINT_MUTATION_LOG"
      return 0
    }
    probe_lock() {
      zsh -f -c "emulate -R zsh; zmodload zsh/system && zsystem flock -t 0 \"\$1\"" \
        zsh "$UPDATE_LOCK_PATH" 2>/dev/null
    }

    local outer_fd="" nested_rc=0
    _sys_update_acquire_lock "$UPDATE_LOCK_PATH" || return 97
    outer_fd="$REPLY"
    [[ "$_SYS_UPDATE_LOCK_HELD" == 1 \
      && "$_SYS_UPDATE_LOCK_HELD_FD" == "$outer_fd" ]] || return 96

    update-system --yes --safe-only || nested_rc=$?
    print -r -- "nested:$nested_rc" >> "$MAINT_MUTATION_LOG"

    # The refused nested run must not release the outer descriptor.
    [[ "$_SYS_UPDATE_LOCK_HELD" == 1 \
      && "$_SYS_UPDATE_LOCK_HELD_FD" == "$outer_fd" ]] || return 95
    ! probe_lock || return 94

    _sys_update_release_lock "$outer_fd" || return 93
    [[ "$_SYS_UPDATE_LOCK_HELD" == 0 \
      && -z "$_SYS_UPDATE_LOCK_HELD_FD" ]] || return 92
    probe_lock || return 91
    (( nested_rc == 1 ))
  '

  [ "$status" -eq 0 ]
  [ "$(cat "$MAINT_MUTATION_LOG")" = "nested:1" ]
  [[ "$output" == *"already running in this shell"* ]]
  assert_no_privilege_network_or_signal
}

hide_cleanup_tools_except() {
  printf '%s' "
    command() {
      if [[ \"\${1:-}\" == \"-v\" ]]; then
        case \"\${2:-}\" in
          $1) ;;
          apt-get|brew|npm|uv|pip|pip3|python3|cargo|rustup|go|snap|pre-commit|aws) return 1 ;;
        esac
      fi
      builtin command \"\$@\"
    }
  "
}

@test "sys maintenance: deep cleanup plans succeed when the Go cache is absent" {
  mkdir -p "$HOME/.cache/tmp"
  cat <<'EOF_GO' > "$TEST_MOCK_BIN/go"
#!/usr/bin/env bash
[[ "$*" == "env GOMODCACHE" ]] || exit 97
printf '%s\n' "$HOME/go/pkg/mod"
EOF_GO
  chmod +x "$TEST_MOCK_BIN/go"

  run run_maintenance_zsh "$(hide_cleanup_tools_except go)
    clean-system --deep --dry-run
  "

  [ "$status" -eq 0 ]
  [[ "$output" == *"Temporary files"* ]]
  [[ "$output" != *"Go module cache"* ]]
  [ ! -s "$MAINT_MUTATION_LOG" ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: a failed cache probe skips only that tool" {
  mkdir -p "$HOME/.cache/tmp"
  printf '%s\n' remove > "$HOME/.cache/tmp/user-cache"
  cat <<'EOF_PIP' > "$TEST_MOCK_BIN/pip"
#!/usr/bin/env bash
if [[ "$*" == "cache dir" ]]; then
  printf '%s\n' "ERROR: pip cache commands can not function since cache is disabled." >&2
  exit 1
fi
printf 'pip %s\n' "$*" >> "$MAINT_MUTATION_LOG"
exit 97
EOF_PIP
  chmod +x "$TEST_MOCK_BIN/pip"

  run run_maintenance_zsh "$(hide_cleanup_tools_except pip)
    clean-system --quick --yes
  "

  [ "$status" -eq 0 ]
  [[ "$output" == *"Skipping pip cache"* ]]
  [ ! -e "$HOME/.cache/tmp/user-cache" ]
  [ ! -s "$MAINT_MUTATION_LOG" ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: cargo cache removal failures fail the cleanup" {
  [ "$(id -u)" -ne 0 ] || skip "root can remove read-only entries"
  local cargo_cache="$HOME/.cargo/registry/cache"
  mkdir -p "$cargo_cache/locked"
  printf '%s\n' keep > "$cargo_cache/locked/crate"
  chmod 500 "$cargo_cache/locked"
  printf '#!/usr/bin/env bash\nexit 97\n' > "$TEST_MOCK_BIN/cargo"
  chmod +x "$TEST_MOCK_BIN/cargo"

  run run_maintenance_zsh "$(hide_cleanup_tools_except cargo)
    clean-system --quick --yes
  "
  chmod 700 "$cargo_cache/locked"

  [ "$status" -ne 0 ]
  [[ "$output" == *"cargo registry cache entries could not be removed"* ]]
  [[ "$output" != *"completed successfully"* ]]
  [ -f "$cargo_cache/locked/crate" ]
}

@test "sys maintenance: clean-snaps removes only disabled revisions and keeps stdout empty" {
  cat <<'EOF_SNAP' > "$TEST_MOCK_BIN/snap"
#!/usr/bin/env bash
case "$1" in
  list)
    printf '%s\n' \
      'Name          Version  Rev    Tracking       Publisher   Notes' \
      'core          16       100    latest/stable  canonical   base,disabled' \
      'core          16       101    latest/stable  canonical   base' \
      'disabled-app  1        7      latest/stable  someone     -' \
      'lxd           5        21029  5.0/stable     canonical   disabled'
    ;;
  remove)
    printf 'snap %s\n' "$*" >> "$MAINT_MUTATION_LOG"
    printf '%s (revision %s) removed\n' "$2" "${3#--revision=}"
    ;;
  *) exit 97 ;;
esac
EOF_SNAP
  chmod +x "$TEST_MOCK_BIN/snap"
  export MOCK_SUDO_ALLOW="__validate__,snap"

  run run_maintenance_zsh '
    _sys_snap_ready() { return 0; }
    clean-snaps --yes >"$HOME/snaps.stdout" 2>"$HOME/snaps.stderr"
  '

  [ "$status" -eq 0 ]
  [ ! -s "$HOME/snaps.stdout" ]
  [ "$(cat "$MAINT_MUTATION_LOG")" = \
    $'snap remove core --revision=100\nsnap remove lxd --revision=21029' ]
  grep -q "core (revision 100) removed" "$HOME/snaps.stderr"
}

@test "sys maintenance: clean-journal reports systemd's suffix-only size" {
  cat <<'EOF_JOURNAL' > "$TEST_MOCK_BIN/journalctl"
#!/usr/bin/env bash
[[ "$*" == "--disk-usage" ]] || exit 97
printf '%s\n' 'Archived and active journals take up 377.0M in the file system.'
EOF_JOURNAL
  chmod +x "$TEST_MOCK_BIN/journalctl"

  run run_maintenance_zsh 'clean-journal --dry-run' unavailable systemd

  [ "$status" -eq 0 ]
  [[ "$output" == *"Current journal size: 377.0M"* ]]
  [ ! -s "$MAINT_MUTATION_LOG" ]
}

@test "sys maintenance: an interrupted journal size query ends clean-journal with its status" {
  cat <<'EOF_JOURNAL' > "$TEST_MOCK_BIN/journalctl"
#!/usr/bin/env bash
case "$*" in
  --disk-usage)
    printf '%s\n' 'Archived and active journals take up 1.2G in the file system.'
    [[ "$JOURNAL_INTERRUPT_AFTER" == vacuum && ! -s "$MAINT_MUTATION_LOG" ]] \
      || exit "$JOURNAL_STATUS"
    ;;
  --vacuum-time=3d) printf 'journalctl %s\n' "$*" >> "$MAINT_MUTATION_LOG" ;;
  *) exit 97 ;;
esac
EOF_JOURNAL
  chmod +x "$TEST_MOCK_BIN/journalctl"
  export MOCK_SUDO_ALLOW="__validate__,journalctl" JOURNAL_STATUS

  for JOURNAL_STATUS in 130 143; do
    export JOURNAL_INTERRUPT_AFTER=plan
    run run_maintenance_zsh 'clean-journal --yes' unavailable systemd
    [ "$status" -eq "$JOURNAL_STATUS" ]
    [ ! -s "$MAINT_MUTATION_LOG" ]
    [ ! -s "$MOCK_SUDO_LOG" ]

    # The vacuum is complete by then, so its result is still reported.
    export JOURNAL_INTERRUPT_AFTER=vacuum
    run run_maintenance_zsh 'clean-journal --yes' unavailable systemd
    [ "$status" -eq "$JOURNAL_STATUS" ]
    [ "$(cat "$MAINT_MUTATION_LOG")" = "journalctl --vacuum-time=3d" ]
    [[ "$output" == *"Current journal size: 1.2G"* ]]
    [[ "$output" == *"Journal cleaned. Now: unknown"* ]]
    : > "$MAINT_MUTATION_LOG"
    : > "$MOCK_SUDO_LOG"
  done
}

@test "sys maintenance: the active fzf executable decides Git versus APT ownership" {
  local fzf_repo="$HOME/.fzf"
  # A host Homebrew (as on a macOS runner) must not claim this fzf.
  printf '#!/bin/sh\n[ "$*" = "list --formula" ] || exit 97\nexit 0\n' > "$TEST_MOCK_BIN/brew"
  chmod +x "$TEST_MOCK_BIN/brew"
  create_maintenance_git_repo "$fzf_repo" 'https://example.invalid/fzf.git'
  mkdir -p "$fzf_repo/bin"
  printf '#!/usr/bin/env bash\nprintf "0.99.0 (git)\\n"\n' > "$fzf_repo/bin/fzf"
  chmod +x "$fzf_repo/bin/fzf"

  run run_maintenance_zsh '
    # Release integrity has dedicated real-path coverage; this test isolates
    # active-owner routing from the separate release publication transaction.
    _sys_update_fzf_verified_release() { return 0; }
    path=("$HOME/.fzf/bin" $path)
    export MAINT_OWNER_PACKAGES=fzf
    _sys_run_logged() {
      print -r -- "$*" >> "$MAINT_MUTATION_LOG"
      return 0
    }
    _sys_step_applies update-fzf || return 21
    update-fzf --yes
  '

  [ "$status" -eq 0 ]
  [[ "$output" != *"Managed by APT"* ]]
  [[ "$output" == *"fzf is already up to date (0.99.0, "* ]]
  [ "$(cat "$MAINT_MUTATION_LOG")" = \
    "git -C ~/.fzf pull --ff-only origin $(type -P git) -C $fzf_repo pull --ff-only origin" ]

  : > "$MAINT_MUTATION_LOG"
  run run_maintenance_zsh '
    export MAINT_OWNER_PACKAGES=fzf
    _sys_run_logged() {
      print -r -- "$*" >> "$MAINT_MUTATION_LOG"
      return 0
    }
    _sys_step_applies update-fzf && return 22
    update-fzf --yes
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"Managed by APT"* ]]
  [ ! -s "$MAINT_MUTATION_LOG" ]
  assert_no_privilege_network_or_signal
}

@test "sys maintenance: Git transport disables configured askpass helpers" {
  run run_maintenance_zsh '
    export GIT_ASKPASS=/usr/bin/false SSH_ASKPASS=/usr/bin/false
    _sys_run_logged() {
      print -r -- "git=${+GIT_ASKPASS}[${GIT_ASKPASS-}] ssh=${+SSH_ASKPASS} prompt=${GIT_TERMINAL_PROMPT-}" \
        >> "$MAINT_MUTATION_LOG"
    }
    _sys_update_git_logged -C "$HOME" status
  '

  [ "$status" -eq 0 ]
  [ "$(cat "$MAINT_MUTATION_LOG")" = "git=1[] ssh=0 prompt=0" ]
}

@test "sys secret plans: all scp user information is withheld" {
  export ZSH="$HOME/.oh-my-zsh"
  create_maintenance_git_repo "$ZSH" 'account@SCP_CANARY47@example.invalid:team/repo.git'
  run run_maintenance_zsh 'update-omz --dry-run --yes >"$HOME/review-data" 2>"$HOME/review-ui"'
  [ "$status" -eq 0 ]
  [ ! -s "$HOME/review-data" ]
  run grep -Fq -- SCP_CANARY47 "$HOME/review-ui" "$HOME/review-data"
  if [ "$status" -ne 1 ]; then
    cat "$HOME/review-ui" >&2
    false
  fi
  grep -Fq -- 'example.invalid:team/repo.git' "$HOME/review-ui"
  assert_no_privilege_network_or_signal
}

@test "sys secret plans: scp path at-signs remain visible" {
  export ZSH="$HOME/.oh-my-zsh"
  create_maintenance_git_repo "$ZSH" 'ordinary@example.invalid:team@work/repo.git'
  run run_maintenance_zsh 'update-omz --dry-run --yes'
  [ "$status" -eq 0 ]
  [[ "$output" == *'***@example.invalid:team@work/repo.git'* ]]
  [[ "$output" != *'ordinary@'* ]]
  assert_no_privilege_network_or_signal
}

assert_ssh_boundary_public_plan() {
  local origin="$1" expected="$2"
  shift 2
  export ZSH="$HOME/.oh-my-zsh"
  create_maintenance_git_repo "$ZSH" "$origin"
  export SSH_BOUNDARY_UI="$TEST_TEMP_DIR/ssh-boundary-ui"
  export SSH_BOUNDARY_DATA="$TEST_TEMP_DIR/ssh-boundary-data"
  run run_maintenance_zsh '
    update-omz --dry-run --yes >"$SSH_BOUNDARY_DATA" 2>"$SSH_BOUNDARY_UI"
  '
  [ "$status" -eq 0 ]
  [ ! -s "$SSH_BOUNDARY_DATA" ]
  local canary
  for canary in "$@"; do
    run grep -F -- "$canary" "$SSH_BOUNDARY_UI" "$SSH_BOUNDARY_DATA"
    [ "$status" -eq 1 ]
  done
  grep -Fq -- "$expected" "$SSH_BOUNDARY_UI"
  [ "$(git -C "$ZSH" remote get-url origin)" = "$origin" ]
  [ ! -s "$MAINT_MUTATION_LOG" ]
  assert_no_privilege_network_or_signal
}

@test "sys secret SSH boundary: public SCP question-mark user information stays hidden" {
  assert_ssh_boundary_public_plan \
    'SCP_PUBLIC_Q_CANARY?rest@example.invalid:team/repo.git' \
    '***@example.invalid:team/repo.git' SCP_PUBLIC_Q_CANARY
}

@test "sys secret SSH boundary: public SCP hash user information stays hidden" {
  assert_ssh_boundary_public_plan \
    'SCP_PUBLIC_H_CANARY#rest@example.invalid:team/repo.git' \
    '***@example.invalid:team/repo.git' SCP_PUBLIC_H_CANARY
}

@test "sys secret SSH boundary: public SSH URI question-mark user information stays hidden" {
  assert_ssh_boundary_public_plan \
    'ssh://SSH_PUBLIC_Q_CANARY?rest@example.invalid/team/repo.git' \
    'ssh://***@example.invalid/team/repo.git' SSH_PUBLIC_Q_CANARY
}

@test "sys secret SSH boundary: public SSH URI hash user information stays hidden" {
  assert_ssh_boundary_public_plan \
    'ssh://SSH_PUBLIC_H_CANARY#rest@example.invalid/team/repo.git' \
    'ssh://***@example.invalid/team/repo.git' SSH_PUBLIC_H_CANARY
}

@test "sys secret SSH boundary: public HTTPS query at-signs never become authority" {
  assert_ssh_boundary_public_plan \
    'https://example.invalid/team/repo.git?token=HTTPS_PUBLIC_QUERY_CANARY@other.invalid#HTTPS_PUBLIC_FRAGMENT_CANARY' \
    'https://example.invalid/team/repo.git (query or fragment redacted)' \
    HTTPS_PUBLIC_QUERY_CANARY HTTPS_PUBLIC_FRAGMENT_CANARY
}

@test "sys secret SSH boundary: public host-only HTTPS query at-signs stay hidden" {
  assert_ssh_boundary_public_plan \
    'https://example.invalid?token=HTTPS_PUBLIC_NOSLASH_CANARY@other.invalid' \
    'https://example.invalid (query or fragment redacted)' HTTPS_PUBLIC_NOSLASH_CANARY
}

@test "sys secret SSH boundary: public SSH path at-signs remain ordinary path data" {
  assert_ssh_boundary_public_plan \
    'ssh://ordinary:SSH_PUBLIC_PASSWORD_CANARY@example.invalid/team@work/repo.git' \
    'ssh://***@example.invalid/team@work/repo.git' SSH_PUBLIC_PASSWORD_CANARY
}

@test "sys secret SSH encoded: public encoded user information uses an exact placeholder" {
  assert_ssh_boundary_public_plan \
    'ssh://SSH_ENCODED_PUBLIC_CANARY%40example.invalid/team/repo.git' \
    '[origin withheld: ambiguous SSH authority]' SSH_ENCODED_PUBLIC_CANARY
  grep -Eq 'Origin:.* \[origin withheld: ambiguous SSH authority\]$' "$SSH_BOUNDARY_UI"
}

@test "sys secret SSH encoded: public Git SSH aliases with encoded authorities stay hidden" {
  local scheme
  for scheme in git+ssh ssh+git; do
    assert_ssh_boundary_public_plan \
      "$scheme://SSH_ALIAS_ENCODED_CANARY%40example.invalid/team/repo.git" \
      '[origin withheld: ambiguous SSH authority]' SSH_ALIAS_ENCODED_CANARY
    grep -Eq 'Origin:.* \[origin withheld: ambiguous SSH authority\]$' "$SSH_BOUNDARY_UI"
    git -C "$ZSH" remote remove origin
  done
}

@test "sys secret SSH encoded: public percent-encoded SSH paths remain visible" {
  assert_ssh_boundary_public_plan \
    'ssh://example.invalid/team%40work/repo.git' \
    'ssh://example.invalid/team%40work/repo.git'
}
