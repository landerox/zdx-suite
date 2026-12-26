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

@test "sys adapter integrity: the package report shows a failed cask or Snap listing as unavailable" {
  brew_fixture
  adapter_mock snap <<'MOCK'
exit 17
MOCK
  export BREW_MODE=failed
  run_adapter linux '
    _sys_linux_snapd_available() { return 0; }
    _sys_diag_npm_global_count() { return 3; }
    _sys_diag_pipx_count() { return 3; }
    NO_COLOR=1 _sys_diag_render_package_records
  '
  [ "$status" -eq 0 ]
  printf '%s\n' "$output"
  [[ "$output" =~ Brew\ formulae:\ +3 ]]
  [[ "$output" =~ Brew\ casks:\ +unavailable ]]
  [[ "$output" =~ Snap\ packages:\ +unavailable ]]
}

@test "sys adapter integrity: a Snap client that is not usable is never run and has no row" {
  adapter_mock pacman <<'MOCK'
printf 'package 1\n'
MOCK
  adapter_mock snap <<'MOCK'
printf 'snap\n' >> "$ADAPTER_CALLS"
exit 17
MOCK
  local mode expected=$'Pacman packages\t1'
  for mode in 777 755; do
    chmod -- "$mode" "$TEST_MOCK_BIN/snap"
    run_adapter linux '
      _sys_linux_snapd_available() { return 0; }
      _sys_linux_diag_package_records pacman
    '
    [ "$status" -eq 0 ]
    [ "$output" = "$expected" ]
    # The same client is run, and its failure is a row, once it is usable.
    expected+=$'\nSnap packages\tunknown'
  done
  run grep -c '^snap$' "$ADAPTER_CALLS"
  [ "$output" = 1 ]
}

@test "sys adapter integrity: WSL refuses a Windows program by drive or .exe name behind any link" {
  local fixture="$TEST_TEMP_DIR/windows" tool
  mkdir -p "$fixture/mnt/D/tools" "$fixture/mnt/D/app" "$fixture/opt/tools"
  for tool in "$fixture/mnt/D/tools/native" "$fixture/opt/tool.EXE" \
    "$fixture/opt/tools/native" \
    "$TEST_MOCK_BIN/direct.exe" "$TEST_MOCK_BIN/linuxexe"; do
    printf '#!%s\n' "$BASH" > "$tool"
    chmod -- 755 "$tool"
  done
  ln -s "$fixture/mnt/D/tools/native" "$TEST_MOCK_BIN/upperdrive"
  ln -s "$fixture/opt/tool.EXE" "$TEST_MOCK_BIN/linked"
  # opt/app/../tools reads as opt/tools, but the link leads to the drive's.
  ln -s "$fixture/mnt/D/app" "$fixture/opt/app"
  run_adapter linux '
    _SYS_CAPABILITIES[environment]=wsl
    _sys_wsl_drive_root() { REPLY="${TEST_TEMP_DIR:A}/windows/mnt"; }
    path+=("$TEST_TEMP_DIR/windows/opt/app/../tools")
    local REPLY tool
    local -a reply
    for tool in upperdrive linked direct.exe linuxexe native; do
      _sys_tool_program "$tool"
      print -r -- "$tool $? ${reply[1]-}"
    done
  '
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "upperdrive 3 Windows executable" ]
  [ "${lines[1]}" = "linked 3 Windows executable" ]
  [ "${lines[2]}" = "direct.exe 3 Windows executable" ]
  [ "${lines[3]}" = "linuxexe 0 " ]
  [ "${lines[4]}" = "native 3 Windows executable" ]
}

@test "sys adapter integrity: a link to a Command Line Tools placeholder is that placeholder" {
  local tool
  adapter_mock xcode-select <<'MOCK'
[[ -n "${CLT_DEVELOPER_DIR:-}" ]] || exit 2
printf '%s\n' "$CLT_DEVELOPER_DIR"
MOCK
  mkdir "$TEST_TEMP_DIR/clt"
  for tool in git python3 pip3; do
    printf '#!%s\nprintf "placeholder %%s\\n" "$0" >> "$ADAPTER_CALLS"\n' "$BASH" \
      > "$TEST_TEMP_DIR/clt/$tool"
    chmod -- 755 "$TEST_TEMP_DIR/clt/$tool"
    ln -s "$TEST_TEMP_DIR/clt/$tool" "$TEST_MOCK_BIN/$tool"
  done
  # A link may give a placeholder a name that is not Apple's.
  ln -s "$TEST_TEMP_DIR/clt/pip3" "$TEST_MOCK_BIN/pip"
  local program='
    _sys_macos_clt_stub_dir() { REPLY="${TEST_TEMP_DIR:A}/clt"; }
    local REPLY tool
    local -a reply
    for tool in git python3 pip3 pip; do
      _sys_tool_program "$tool"
      print -r -- "$tool $? ${reply[1]-}"
    done
  '
  run_adapter darwin "$program"'
    _sys_clean_pip_cache_dir
    print -r -- "pip cache $?"
  '
  [ "$status" -eq 0 ]
  [ "$output" = "git 3 Command Line Tools placeholder
python3 3 Command Line Tools placeholder
pip3 3 Command Line Tools placeholder
pip 3 Command Line Tools placeholder
pip cache 1" ]
  run grep -c '^placeholder' "$ADAPTER_CALLS"
  [ "$output" = 0 ]

  # With an installed developer directory the same files are the tools.
  export CLT_DEVELOPER_DIR="$TEST_TEMP_DIR"
  run_adapter darwin "$program"
  [ "$status" -eq 0 ]
  [ "$output" = $'git 0 \npython3 0 \npip3 0 \npip 0 ' ]
}

@test "sys adapter integrity: Darwin zombie names are not cut at the output width" {
  # BSD ps cuts each line at the terminal width or at 79 columns unless -ww
  # asks for the whole command.
  adapter_mock ps <<'MOCK'
line='4242 Z /Applications/Visual Studio Code.app/Contents/Frameworks/Code Helper (Plugin).app/Contents/MacOS/Code Helper (Plugin)'
[[ "$*" == *ww* ]] || line=${line:0:79}
printf '%s\n' "$line"
MOCK
  run_adapter darwin '_sys_macos_diag_zombie_records'
  [ "$status" -eq 0 ]
  [[ "$output" == *"Code Helper (Plugin).app/Contents/MacOS/Code Helper (Plugin)" ]]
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

@test "sys adapter integrity: Darwin swap fractions survive an awk that reads a comma radix" {
  local real_awk
  real_awk=$(command -v awk)
  adapter_mock sysctl <<'MOCK'
case "$*" in
  '-n hw.memsize') printf '17179869184\n' ;;
  '-n kern.memorystatus_level') printf '50\n' ;;
  '-n vm.swapusage')
    printf 'total = 4.75G  used = 3.25G  free = 1.50G  (encrypted)\n' ;;
  *) exit 97 ;;
esac
MOCK
  # macOS awk reads numbers with the locale's radix, so under a comma locale it
  # stops at a dot unless it runs in the C locale.
  adapter_mock awk <<MOCK
[[ "\${LC_ALL-}" == C ]] && exec "$real_awk" "\$@"
sed 's/\([0-9]\)[.][0-9]*/\1/g' | "$real_awk" "\$@"
MOCK
  run_adapter darwin '
    local -x LC_ALL="$TEST_UTF8_LOCALE"
    _sys_macos_diag_memory_record
  '
  [ "$status" -eq 0 ]
  [ "$output" = $'17179869184\t8589934592\t5100273664\t1610612736' ]
}

@test "sys adapter integrity: Linux memory parsing runs awk in the C locale" {
  local real_awk
  real_awk=$(command -v awk)
  adapter_mock awk <<MOCK
exec "$real_awk" "\$@"
MOCK
  printf 'MemTotal: 1000 kB\nMemFree: 100 kB\nMemAvailable: 500 kB\nSwapTotal: 0 kB\nSwapFree: 0 kB\n' \
    > "$HOME/meminfo"
  run_adapter linux '
    local -x LC_ALL="$TEST_UTF8_LOCALE"
    functions[_sys_linux_diag_memory_record]="${functions[_sys_linux_diag_memory_record]//\/proc\/meminfo/$HOME/meminfo}"
    _sys_linux_diag_memory_record
  '
  [ "$status" -eq 0 ]
  [ "$output" = $'1024000\t512000\t0\t0' ]
  # The last field of each logged call is the locale it ran in.
  grep -q $'\tC$' "$ADAPTER_CALLS"
  run grep -q $'\t'"$TEST_UTF8_LOCALE"'$' "$ADAPTER_CALLS"
  [ "$status" -eq 1 ]
}

@test "sys adapter integrity: Linux memory keeps an explicit zero and leaves absent swap unknown" {
  # name|expected record; each fixture adds its fields to the common ones.
  local row name fields expected failures=0
  for row in \
    'exhausted|MemAvailable: 0 kB\nSwapTotal: 2048 kB\nSwapFree: 0 kB|1024000\t0\t2097152\t0' \
    'legacy|SwapTotal: 0 kB\nSwapFree: 0 kB|1024000\t307200\t0\t0' \
    'no-swap-fields|MemAvailable: 500 kB|1024000\t512000\tunknown\tunknown'; do
    IFS='|' read -r name fields expected <<< "$row"
    printf 'MemTotal: 1000 kB\nMemFree: 100 kB\nBuffers: 0 kB\nCached: 250 kB\nSReclaimable: 0 kB\nShmem: 50 kB\n%b\n' \
      "$fields" > "$HOME/meminfo"
    run_adapter linux '
      functions[_sys_linux_diag_memory_record]="${functions[_sys_linux_diag_memory_record]//\/proc\/meminfo/$HOME/meminfo}"
      _sys_linux_diag_memory_record
    '
    if [[ "$status" -ne 0 || "$output" != "$(printf '%b' "$expected")" ]]; then
      printf '%s: status=%s output=%q\n' "$name" "$status" "$output"
      failures=$((failures + 1))
    fi
  done
  [ "$failures" -eq 0 ]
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
