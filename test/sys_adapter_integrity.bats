#!/usr/bin/env bats
# Native adapter facts that depend on each probe's own result and locale: a
# failed Homebrew cask listing, and the decimals that Darwin's sysctl prints.
# Every program is a mock on PATH; no host package or kernel state is read.
# shellcheck disable=SC2016  # Zsh expands the quoted code, not Bash.

setup() {
  load test_helper
  export ADAPTER_CALLS="$TEST_TEMP_DIR/adapter.calls"
  : > "$ADAPTER_CALLS"
}

teardown() {
  cleanup_sandbox
}

# adapter_mock TOOL: install TOOL on PATH with the Bash body read from stdin.
# Each call records its arguments and the LC_ALL value it inherited.
adapter_mock() {
  {
    printf '#!%s\n' "$BASH"
    printf '%s\n' 'printf "%s\t%s\n" "${0##*/} $*" "${LC_ALL-unset}" >> "$ADAPTER_CALLS"'
    cat
  } > "$TEST_MOCK_BIN/$1" || return 1
  chmod -- 755 "$TEST_MOCK_BIN/$1"
}

# run_adapter OS CODE: run CODE with the capability registry pinned to OS. The
# probe deadline runs the selected program directly, so no signal is sent.
run_adapter() {
  run run_zsh '
    _SYS_CAPABILITIES=(os '"$1"' environment native architecture x86_64
      package_manager brew os_updates_backend unavailable
      service_manager unavailable process_backend unavailable
      ports_backend unavailable privilege unavailable snapd unavailable
      wsl_interop unavailable)
    _SYS_CAPABILITIES_READY=1
    _sys_capabilities_refresh() { return 0; }
    _sys_linux_snapd_available() { return 1; }
    _sys_run_with_timeout() {
      [[ "${1-}" == <1-> ]] || return 96
      shift
      "$@"
    }
    '"$2"'
  '
}

# The formula listing has three entries; BREW_MODE selects the cask listing.
brew_fixture() {
  adapter_mock brew <<'MOCK'
case "$*" in
  'list --formula')
    [[ "$BREW_MODE" != formula-failed ]] || exit 17
    printf 'git\njq\nzsh\n' ;;
  'list --cask')
    case "$BREW_MODE" in
      empty) ;;
      failed) exit 17 ;;
      timeout) printf 'iterm2\n'; exit 124 ;;
      *) printf 'iterm2\nfirefox\n' ;;
    esac ;;
  *) exit 97 ;;
esac
MOCK
}

@test "sys adapter integrity: a failed Homebrew cask listing is unknown and keeps the formula count" {
  brew_fixture
  local platform producer mode casks failures=0
  for platform in darwin linux; do
    producer=_sys_linux_diag_package_records
    [[ "$platform" == linux ]] || producer=_sys_macos_diag_package_records
    for mode in known empty failed timeout; do
      case "$mode" in
        known) casks=2 ;;
        empty) casks=0 ;;
        *) casks=unknown ;;
      esac
      export BREW_MODE="$mode"
      run_adapter "$platform" "$producer brew"
      if [[ "$status" -ne 0 || "$output" != $'Brew formulae\t3\nBrew casks\t'"$casks" ]]; then
        printf '%s %s: status=%s output=%q\n' "$platform" "$mode" "$status" "$output"
        failures=$((failures + 1))
      fi
    done
    # Without the formula listing there is no Homebrew record at all.
    export BREW_MODE=formula-failed
    run_adapter "$platform" "$producer brew"
    if [[ "$status" -ne 1 || -n "$output" ]]; then
      printf '%s formula-failed: status=%s output=%q\n' "$platform" "$status" "$output"
      failures=$((failures + 1))
    fi
  done
  [ "$failures" -eq 0 ]
}

@test "sys adapter integrity: the package report never shows a failed cask listing as zero casks" {
  brew_fixture
  export BREW_MODE=failed
  run_adapter darwin '
    _sys_diag_npm_global_count() { return 3; }
    _sys_diag_pipx_count() { return 3; }
    NO_COLOR=1 _sys_diag_render_package_records
  '
  [ "$status" -eq 0 ]
  printf '%s\n' "$output"
  [[ "$output" =~ Brew\ formulae:\ +3 ]]
  if [[ "$output" =~ Brew\ casks:\ +0 ]]; then return 1; fi
}

@test "sys adapter integrity: Darwin swap and load probes read decimals in the C locale" {
  # Apple's sysctl prints decimals with the radix of the locale it inherits.
  # This stand-in uses a comma, as a German or French locale does, unless the
  # probe runs in the C locale.
  adapter_mock sysctl <<'MOCK'
radix=,
[[ "${LC_ALL-}" != C ]] || radix=.
case "$*" in
  '-n hw.memsize') printf '17179869184\n' ;;
  '-n kern.memorystatus_level') printf '50\n' ;;
  '-n vm.swapusage')
    printf 'total = 2048%s00M  used = 512%s25M  free = 1535%s75M  (encrypted)\n' \
      "$radix" "$radix" "$radix" ;;
  '-n kern.boottime')
    printf '{ sec = 1700000000, usec = 0 } Tue Nov 14 22:13:20 2023\n' ;;
  '-n vm.loadavg') printf '{ 1%s52 1%s48 1%s40 }\n' "$radix" "$radix" "$radix" ;;
  *) exit 97 ;;
esac
MOCK
  adapter_mock date <<'MOCK'
[[ "$*" == +%s ]] || exit 97
printf '1700003600\n'
MOCK

  run_adapter darwin '
    local -x LC_ALL="$TEST_UTF8_LOCALE"
    _sys_macos_diag_memory_record > "$HOME/memory.out" 2> "$HOME/memory.err" || exit 81
    _sys_macos_diag_runtime_record > "$HOME/runtime.out" 2> "$HOME/runtime.err" || exit 82
    print -r -- "$LC_ALL" > "$HOME/caller.locale"
  '

  cat "$ADAPTER_CALLS"
  [ "$status" -eq 0 ]
  [ ! -s "$HOME/memory.err" ]
  [ ! -s "$HOME/runtime.err" ]
  # 2048.00M of swap and 1535.75M free, in bytes; one hour of uptime.
  [ "$(cat "$HOME/memory.out")" = $'17179869184\t8589934592\t2147483648\t1610350592' ]
  [ "$(cat "$HOME/runtime.out")" = $'3600\t1.52\t1.48\t1.40' ]
  grep -Fxq $'sysctl -n vm.swapusage\tC' "$ADAPTER_CALLS"
  grep -Fxq $'sysctl -n vm.loadavg\tC' "$ADAPTER_CALLS"
  # Only the probes run in the C locale; the caller keeps its own.
  [ "$(cat "$HOME/caller.locale")" = "$TEST_UTF8_LOCALE" ]
}

@test "sys adapter integrity: Darwin requires a complete set of numeric vm_stat page counts" {
  adapter_mock sysctl <<'MOCK'
case "$*" in
  '-n hw.memsize') printf '68719476736\n' ;;
  '-n vm.swapusage') printf 'total = 0M  used = 0M  free = 0M\n' ;;
  *) exit 1 ;;
esac
MOCK
  adapter_mock vm_stat <<'MOCK'
printf 'Mach Virtual Memory Statistics: (page size of 4096 bytes)\n'
printf 'Pages free: 12000000.\nPages inactive: 0.\n'
case "$VM_PAGE_CASE" in
  complete) printf 'Pages speculative: 2.\n' ;;
  duplicate) printf 'Pages speculative: 2.\nPages free: 1.\n' ;;
  malformed) printf 'Pages speculative: -2.\n' ;;
esac
MOCK
  export VM_PAGE_CASE=complete
  run_adapter darwin '_sys_macos_diag_memory_record'
  [ "$status" -eq 0 ]
  [ "$output" = $'68719476736\t49152008192\t0\t0' ]
  for VM_PAGE_CASE in missing duplicate malformed; do
    run_adapter darwin '_sys_macos_diag_memory_record'
    [ "$status" -eq 1 ]
    [ -z "$output" ]
  done
}
